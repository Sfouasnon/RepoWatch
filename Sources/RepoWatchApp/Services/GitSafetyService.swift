import CryptoKit
import Darwin
import Foundation

struct GitLockInfo: Identifiable, Codable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let displayPath: String
    let ownerName: String
    let ownerID: UInt
    let modifiedAt: Date
    let isOpenByProcess: Bool
    let isOwnedByCurrentUser: Bool
    let isOldEnoughToRecover: Bool

    var canAttemptRecovery: Bool { !isOpenByProcess && isOldEnoughToRecover }

    var summary: String {
        let age = RelativeDateTimeFormatter().localizedString(for: modifiedAt, relativeTo: Date())
        let activity = isOpenByProcess ? "open by a process" : "not open by a visible process"
        return "\(displayPath) — owner \(ownerName) (uid \(ownerID)), modified \(age), \(activity)"
    }
}

struct GitRepositorySafetyState: Sendable {
    let locks: [GitLockInfo]
    let operationsInProgress: [String]
    let characteristics: [String]

    var isBusy: Bool { !locks.isEmpty || !operationsInProgress.isEmpty }
}

struct GitLockRecoveryResult: Sendable {
    let succeeded: Bool
    let title: String
    let detail: String
}

struct GitSafetyService: Sendable {
    private let runner = CommandRunner()
    private let staleAge: TimeInterval = 5 * 60

    func inspect(_ repositoryPath: String) async -> GitRepositorySafetyState {
        let gitDirectoryResult = await git(["rev-parse", "--absolute-git-dir"], in: repositoryPath)
        guard gitDirectoryResult.succeeded else {
            return GitRepositorySafetyState(locks: [], operationsInProgress: [], characteristics: [])
        }
        let gitDirectory = gitDirectoryResult.stdout.trimmed
        let commonDirectoryResult = await git(["rev-parse", "--git-common-dir"], in: repositoryPath)
        let commonDirectory = absolutePath(commonDirectoryResult.stdout.trimmed, relativeTo: repositoryPath)
        let roots = Array(Set([gitDirectory, commonDirectory].filter { !$0.isEmpty }))

        var lockPaths: Set<String> = []
        for root in roots {
            lockPaths.formUnion(lockFiles(below: root))
        }

        var locks: [GitLockInfo] = []
        for path in lockPaths.sorted() {
            if let lock = await lockInfo(path: path, gitDirectory: gitDirectory) {
                locks.append(lock)
            }
        }

        let markers: [(String, String)] = [
            ("MERGE_HEAD", "Merge"),
            ("CHERRY_PICK_HEAD", "Cherry-pick"),
            ("REVERT_HEAD", "Revert"),
            ("BISECT_LOG", "Bisect"),
            ("rebase-merge", "Rebase"),
            ("rebase-apply", "Rebase")
        ]
        var operations: Set<String> = []
        for (gitPath, label) in markers {
            let result = await git(["rev-parse", "--git-path", gitPath], in: repositoryPath)
            if result.succeeded, FileManager.default.fileExists(atPath: absolutePath(result.stdout.trimmed, relativeTo: repositoryPath)) {
                operations.insert(label)
            }
        }

        var characteristics: [String] = []
        let shallow = await git(["rev-parse", "--is-shallow-repository"], in: repositoryPath)
        if shallow.succeeded, shallow.stdout.trimmed == "true" { characteristics.append("Shallow clone") }
        let sparse = await git(["config", "--bool", "core.sparseCheckout"], in: repositoryPath)
        if sparse.succeeded, sparse.stdout.trimmed == "true" { characteristics.append("Sparse checkout") }
        if !commonDirectory.isEmpty, URL(fileURLWithPath: commonDirectory).standardizedFileURL.path != URL(fileURLWithPath: gitDirectory).standardizedFileURL.path {
            characteristics.append("Linked worktree")
        }
        if FileManager.default.fileExists(atPath: URL(fileURLWithPath: repositoryPath).appendingPathComponent(".gitmodules").path) {
            characteristics.append("Uses submodules")
        }
        let attributes = URL(fileURLWithPath: repositoryPath).appendingPathComponent(".gitattributes")
        if let contents = try? String(contentsOf: attributes, encoding: .utf8), contents.contains("filter=lfs") {
            characteristics.append("Uses Git LFS")
        }
        let hooksPath = await git(["config", "--path", "core.hooksPath"], in: repositoryPath)
        let defaultHooks = URL(fileURLWithPath: gitDirectory).appendingPathComponent("hooks")
        let configuredHooks = hooksPath.succeeded && !hooksPath.stdout.trimmed.isEmpty
        let defaultHookEntries = (try? FileManager.default.contentsOfDirectory(atPath: defaultHooks.path)) ?? []
        if configuredHooks || defaultHookEntries.contains(where: { !$0.hasSuffix(".sample") }) {
            characteristics.append("Git hooks configured")
        }
        let filters = await git(["config", "--get-regexp", "^filter\\..*\\.(clean|smudge|process)$"], in: repositoryPath)
        if filters.succeeded, !filters.stdout.trimmed.isEmpty { characteristics.append("Custom Git filters configured") }
        return GitRepositorySafetyState(
            locks: locks,
            operationsInProgress: operations.sorted(),
            characteristics: characteristics
        )
    }

    func fingerprint(_ repositoryPath: String) async -> String {
        async let head = git(["rev-parse", "--verify", "HEAD"], in: repositoryPath)
        async let index = git(["diff", "--cached", "--binary", "--no-ext-diff"], in: repositoryPath, timeout: 60)
        async let worktree = git(["status", "--porcelain=v1", "-z", "--untracked-files=all"], in: repositoryPath, timeout: 60)
        let values = await [head.stdout, index.stdout, worktree.stdout]
        let digest = SHA256.hash(data: Data(values.joined(separator: "\u{0}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func recoverLocks(_ selectedPaths: Set<String>, in repositoryPath: String) async -> GitLockRecoveryResult {
        let before = await inspect(repositoryPath)
        guard before.operationsInProgress.isEmpty else {
            return GitLockRecoveryResult(succeeded: false, title: "Git operation in progress", detail: "Finish or abort \(before.operationsInProgress.joined(separator: ", ")) before recovering a lock.")
        }
        let selected = before.locks.filter { selectedPaths.contains($0.displayPath) }
        guard !selected.isEmpty else {
            return GitLockRecoveryResult(succeeded: false, title: "No locks selected", detail: "Select at least one verified stale lock.")
        }
        guard selected.allSatisfy(\.canAttemptRecovery) else {
            return GitLockRecoveryResult(succeeded: false, title: "Lock may still be active", detail: "RepoWatch only removes locks that are at least five minutes old and are not open by a visible process.")
        }

        let repositoryGitDirectory = await gitDirectory(for: repositoryPath)
        for lock in selected {
            guard let current = await lockInfo(path: lock.path, gitDirectory: repositoryGitDirectory),
                  current.modifiedAt == lock.modifiedAt,
                  current.canAttemptRecovery else {
                return GitLockRecoveryResult(succeeded: false, title: "Lock changed", detail: "\(lock.displayPath) changed during verification. Nothing was removed.")
            }
        }
        do {
            for lock in selected { try FileManager.default.removeItem(atPath: lock.path) }
            return GitLockRecoveryResult(succeeded: true, title: "Stale lock removed", detail: "Removed \(selected.count) stale Git lock file(s). No repository content or history was changed.")
        } catch {
            return GitLockRecoveryResult(succeeded: false, title: "Lock could not be removed", detail: "\(error.localizedDescription) The lock may belong to another macOS user; ask that user to finish Git, or have an administrator remove this exact verified-stale file.")
        }
    }

    private func lockInfo(path: String, gitDirectory: String) async -> GitLockInfo? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        let owner = attributes[.ownerAccountName] as? String ?? "Unknown"
        let ownerID = (attributes[.ownerAccountID] as? NSNumber)?.uintValue ?? UInt.max
        let lsof = await runner.run("lsof", arguments: ["-F", "p", "--", path], timeout: 5)
        let canonicalPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let canonicalGitDirectory = URL(fileURLWithPath: gitDirectory).resolvingSymlinksInPath().path
        let display = canonicalPath.hasPrefix(canonicalGitDirectory + "/")
            ? String(canonicalPath.dropFirst(canonicalGitDirectory.count + 1))
            : path
        return GitLockInfo(
            path: path,
            displayPath: display,
            ownerName: owner,
            ownerID: ownerID,
            modifiedAt: modified,
            isOpenByProcess: lsof.succeeded && !lsof.stdout.trimmed.isEmpty,
            isOwnedByCurrentUser: ownerID == UInt(getuid()),
            isOldEnoughToRecover: Date().timeIntervalSince(modified) >= staleAge
        )
    }

    private func lockFiles(below root: String) -> Set<String> {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return [] }
        var result: Set<String> = []
        for case let fileURL as URL in enumerator {
            let relative = fileURL.path.replacingOccurrences(of: rootURL.path + "/", with: "")
            if relative == "objects" || relative == "lfs/objects" {
                enumerator.skipDescendants()
                continue
            }
            if fileURL.lastPathComponent.hasSuffix(".lock") {
                result.insert(fileURL.standardizedFileURL.path)
            }
        }
        return result
    }

    private func gitDirectory(for repositoryPath: String) async -> String {
        let result = await git(["rev-parse", "--absolute-git-dir"], in: repositoryPath)
        return result.succeeded ? result.stdout.trimmed : ""
    }

    private func absolutePath(_ value: String, relativeTo root: String) -> String {
        guard !value.isEmpty else { return "" }
        if value.hasPrefix("/") { return URL(fileURLWithPath: value).standardizedFileURL.path }
        return URL(fileURLWithPath: root).appendingPathComponent(value).standardizedFileURL.path
    }

    private func git(_ arguments: [String], in root: String, timeout: TimeInterval = 20) async -> CommandResult {
        await runner.run("git", arguments: arguments, in: root, timeout: timeout)
    }
}
