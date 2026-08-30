import Foundation

struct GitIgnoreSuggestion: Identifiable, Hashable, Sendable {
    var id: String { pattern }
    let pattern: String
    let title: String
    let reason: String
}

struct GitIgnorePreview: Sendable {
    let repositoryID: UUID
    let repositoryRoot: String
    let originalContents: String
    let originalFileExists: Bool
    let suggestions: [GitIgnoreSuggestion]
    let canEdit: Bool
    let blocker: String?
}

struct GitIgnoreResult: Sendable {
    let succeeded: Bool
    let title: String
    let detail: String
}

enum GitIgnoreSelectionError: LocalizedError {
    case outsideRepository
    case repositoryRoot
    case gitMetadata
    case gitIgnoreItself
    case unsupportedName

    var errorDescription: String? {
        switch self {
        case .outsideRepository: "Choose files or folders inside this repository."
        case .repositoryRoot: "Choose an item inside the repository rather than the repository folder itself."
        case .gitMetadata: "RepoWatch will not add Git's internal .git directory to .gitignore."
        case .gitIgnoreItself: "The .gitignore file cannot ignore itself."
        case .unsupportedName: "Git ignore rules cannot safely represent a selected name containing a line break."
        }
    }
}

struct GitIgnoreService: Sendable {
    private let runner = CommandRunner()
    private let coordinator = RepositoryOperationCoordinator.shared

    func prepare(for repository: RepositoryRecord) async -> GitIgnorePreview {
        await coordinator.withExclusiveAccess(to: repository.path) {
            await prepareUnlocked(for: repository)
        }
    }

    private func prepareUnlocked(for repository: RepositoryRecord) async -> GitIgnorePreview {
        let rootResult = await git(["rev-parse", "--show-toplevel"], in: repository.path)
        guard rootResult.succeeded else {
            return blocked(repository, reason: "Connect or initialize this folder as a Git repository first.")
        }

        let root = rootResult.stdout.trimmed
        let ignoreURL = URL(fileURLWithPath: root).appendingPathComponent(".gitignore")
        let exists = FileManager.default.fileExists(atPath: ignoreURL.path)

        if exists, isSymbolicLink(ignoreURL) {
            return blocked(repository, root: root, reason: "The repository's .gitignore is a symbolic link. RepoWatch will not edit a file outside the verified project path.")
        }

        let original: String
        if exists {
            guard let value = try? String(contentsOf: ignoreURL, encoding: .utf8) else {
                return blocked(repository, root: root, reason: ".gitignore is not readable UTF-8 text, so RepoWatch will not replace it.")
            }
            original = value
        } else {
            original = ""
        }

        let untrackedResult = await git(["status", "--porcelain=v1", "--untracked-files=normal"], in: root)
        let untracked = Set(
            untrackedResult.stdout
                .split(separator: "\n")
                .compactMap { line -> String? in
                    let value = String(line)
                    guard value.hasPrefix("?? ") else { return nil }
                    return String(value.dropFirst(3)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                }
        )

        return GitIgnorePreview(
            repositoryID: repository.id,
            repositoryRoot: root,
            originalContents: original,
            originalFileExists: exists,
            suggestions: suggestions(at: root, untracked: untracked, existing: original),
            canEdit: true,
            blocker: nil
        )
    }

    func save(_ contents: String, from preview: GitIgnorePreview) async -> GitIgnoreResult {
        await coordinator.withExclusiveAccess(to: preview.repositoryRoot) {
            await saveUnlocked(contents, from: preview)
        }
    }

    private func saveUnlocked(_ contents: String, from preview: GitIgnorePreview) async -> GitIgnoreResult {
        guard preview.canEdit else {
            return GitIgnoreResult(succeeded: false, title: "Git Ignore unavailable", detail: preview.blocker ?? "Prepare a fresh preview.")
        }

        let ignoreURL = URL(fileURLWithPath: preview.repositoryRoot).appendingPathComponent(".gitignore")
        let existsNow = FileManager.default.fileExists(atPath: ignoreURL.path)
        guard existsNow == preview.originalFileExists else {
            return staleResult
        }
        if existsNow {
            guard !isSymbolicLink(ignoreURL),
                  let current = try? String(contentsOf: ignoreURL, encoding: .utf8),
                  current == preview.originalContents else {
                return staleResult
            }
        }

        guard contents != preview.originalContents else {
            return GitIgnoreResult(succeeded: false, title: "No changes to save", detail: "The proposed .gitignore matches the current file.")
        }

        do {
            try Data(contents.utf8).write(to: ignoreURL, options: .atomic)
            return GitIgnoreResult(
                succeeded: true,
                title: ".gitignore updated",
                detail: "Only .gitignore changed. No files were deleted, untracked, staged, committed, or pushed."
            )
        } catch {
            return GitIgnoreResult(succeeded: false, title: ".gitignore could not be saved", detail: error.localizedDescription)
        }
    }

    func exactRule(for selectedURL: URL, within repositoryRoot: String) throws -> String {
        let rootURL = URL(fileURLWithPath: repositoryRoot, isDirectory: true).standardizedFileURL
        let itemURL = selectedURL.standardizedFileURL
        let rootPath = rootURL.path.hasSuffix("/") ? String(rootURL.path.dropLast()) : rootURL.path
        let itemPath = itemURL.path

        guard itemPath != rootPath else { throw GitIgnoreSelectionError.repositoryRoot }
        guard itemPath.hasPrefix(rootPath + "/") else { throw GitIgnoreSelectionError.outsideRepository }

        let relative = String(itemPath.dropFirst(rootPath.count + 1))
        guard !relative.contains("\n"), !relative.contains("\r") else {
            throw GitIgnoreSelectionError.unsupportedName
        }
        guard relative != ".git", !relative.hasPrefix(".git/") else {
            throw GitIgnoreSelectionError.gitMetadata
        }
        guard relative != ".gitignore" else {
            throw GitIgnoreSelectionError.gitIgnoreItself
        }

        let escaped = relative.reduce(into: "") { result, character in
            if "\\*?[]".contains(character) {
                result.append("\\")
            }
            result.append(character)
        }
        let isDirectory = (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        return "/" + escaped + (isDirectory ? "/" : "")
    }

    private func suggestions(at root: String, untracked: Set<String>, existing: String) -> [GitIgnoreSuggestion] {
        let rootURL = URL(fileURLWithPath: root)
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        var values: [GitIgnoreSuggestion] = []

        func add(_ pattern: String, _ title: String, _ reason: String, when condition: Bool = true) {
            guard condition, !containsRule(pattern, in: existing), !values.contains(where: { $0.pattern == pattern }) else { return }
            values.append(GitIgnoreSuggestion(pattern: pattern, title: title, reason: reason))
        }

        func exists(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: rootURL.appendingPathComponent(path).path)
        }

        add(".DS_Store", "macOS metadata", "Finder creates this file; it is not project source.")

        let environmentFiles = entries.filter {
            $0 == ".env" || ($0.hasPrefix(".env.") && !$0.hasSuffix(".example") && !$0.hasSuffix(".sample"))
        }
        for name in environmentFiles.sorted() {
            add(name, "Local environment file", "Environment files commonly contain machine-specific settings or secrets.")
        }

        if exists("Package.swift") {
            add(".build/", "Swift build output", "Swift Package Manager can recreate this directory.", when: exists(".build") || untracked.contains(".build/"))
            add(".swiftpm/", "SwiftPM workspace data", "Local Swift Package Manager workspace state.", when: exists(".swiftpm") || untracked.contains(".swiftpm/"))
        }

        if exists("package.json") {
            add("node_modules/", "Node dependencies", "Package managers recreate installed dependencies.", when: exists("node_modules") || untracked.contains("node_modules/"))
            add(".next/", "Next.js build output", "Next.js recreates this generated directory.", when: exists(".next") || untracked.contains(".next/"))
            add("coverage/", "Test coverage output", "Coverage reports are generated artifacts.", when: exists("coverage") || untracked.contains("coverage/"))
            for match in DeterministicRecommendationEngine.viteTimestampPatterns(in: Array(untracked)) {
                add(match.pattern, "Vite timestamp files", "\(match.count) untracked generated Vite configuration files share this pattern.")
            }
        }

        let hasXcodeProject = entries.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
        if hasXcodeProject {
            add("DerivedData/", "Xcode build data", "Xcode can regenerate derived build products.", when: exists("DerivedData") || untracked.contains("DerivedData/"))
            add("xcuserdata/", "Xcode user settings", "Per-user Xcode workspace state should stay local.")
            add("*.xcuserstate", "Xcode UI state", "Per-user Xcode window and workspace state.")
        }

        let hasPython = exists("pyproject.toml") || exists("requirements.txt") || exists("Pipfile")
        if hasPython {
            add(".venv/", "Python virtual environment", "The environment can be recreated from dependency declarations.", when: exists(".venv") || untracked.contains(".venv/"))
            add("venv/", "Python virtual environment", "The environment can be recreated from dependency declarations.", when: exists("venv") || untracked.contains("venv/"))
            add("__pycache__/", "Python bytecode cache", "Python recreates bytecode caches.")
            add("*.py[cod]", "Python bytecode", "Compiled Python files are generated artifacts.")
        }

        add(".vercel/", "Vercel local link", "Vercel recreates this local project-link directory.", when: exists(".vercel") || untracked.contains(".vercel/"))

        return values.sorted { $0.pattern.localizedStandardCompare($1.pattern) == .orderedAscending }
    }

    private func containsRule(_ pattern: String, in contents: String) -> Bool {
        contents.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .contains(pattern)
    }

    private func isSymbolicLink(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]) else { return false }
        return values.isSymbolicLink == true
    }

    private func blocked(_ repository: RepositoryRecord, root: String? = nil, reason: String) -> GitIgnorePreview {
        GitIgnorePreview(
            repositoryID: repository.id,
            repositoryRoot: root ?? repository.path,
            originalContents: "",
            originalFileExists: false,
            suggestions: [],
            canEdit: false,
            blocker: reason
        )
    }

    private var staleResult: GitIgnoreResult {
        GitIgnoreResult(
            succeeded: false,
            title: ".gitignore changed",
            detail: "The file changed after the preview. RepoWatch refused to overwrite it; reopen Git Ignore and review the latest version."
        )
    }

    private func git(_ arguments: [String], in root: String) async -> CommandResult {
        await runner.run("git", arguments: arguments, in: root)
    }
}
