import Foundation

struct RepositoryScanner: Sendable {
    private let runner = CommandRunner()
    private let safety = GitSafetyService()
    private let gitHubWorkflow = GitHubWorkflowService()
    private let coordinator = RepositoryOperationCoordinator.shared

    func scan(_ repository: RepositoryRecord) async -> RepositorySnapshot {
        await coordinator.withExclusiveAccess(to: repository.path) {
            await scanUnlocked(repository)
        }
    }

    private func scanUnlocked(_ repository: RepositoryRecord) async -> RepositorySnapshot {
        let path = repository.path
        let gitRoot = await git(["rev-parse", "--show-toplevel"], in: path)

        guard gitRoot.succeeded else {
            let recommendations = await nestedRepositoryRecommendations(in: path)
            let finding = Finding(
                kind: .git,
                status: .red,
                title: "Not a Git repository",
                detail: recommendations.isEmpty
                    ? cleanError(gitRoot)
                    : "The selected folder is not a Git repository, but RepoWatch found \(recommendations.count) nested Git project\(recommendations.count == 1 ? "" : "s")."
            )
            return snapshot(
                repository,
                status: .red,
                summary: "This folder is not a readable Git repository",
                findings: [finding],
                recommendations: recommendations
            )
        }

        let root = gitRoot.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let branchResult = await git(["branch", "--show-current"], in: root)
        let branch = branchResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let headResult = await git(["rev-parse", "HEAD"], in: root)
        let headSHA = trimmedOrNil(headResult.stdout)
        let remoteURLResult = await git(["remote", "get-url", "origin"], in: root)
        let remoteURL = trimmedOrNil(remoteURLResult.stdout)

        var findings: [Finding] = []
        var localStatus: StoplightStatus = .green
        var githubStatus: StoplightStatus = .green

        let safetyState = await safety.inspect(root)
        if !safetyState.locks.isEmpty {
            localStatus = StoplightStatus.worst([localStatus, .yellow])
            findings.append(Finding(
                kind: .git,
                status: .yellow,
                title: "Git metadata is locked",
                detail: safetyState.locks.map(\.summary).joined(separator: "\n")
            ))
        }
        if !safetyState.operationsInProgress.isEmpty {
            localStatus = .red
            findings.append(Finding(
                kind: .git,
                status: .red,
                title: "Git operation needs completion",
                detail: "In progress: \(safetyState.operationsInProgress.joined(separator: ", ")). Finish or abort it in the Git client that started it."
            ))
        }
        if !safetyState.characteristics.isEmpty {
            findings.append(Finding(
                kind: .git,
                status: .green,
                title: "Repository configuration detected",
                detail: safetyState.characteristics.joined(separator: " · ")
            ))
        }

        if branch.isEmpty {
            localStatus = .red
            findings.append(Finding(
                kind: .git,
                status: .red,
                title: "Detached HEAD",
                detail: "Check out an intentional branch before publishing or synchronizing this repository."
            ))
        }

        var fetched = false
        if remoteURL != nil {
            let fetch = await git(["fetch", "--quiet", "--no-tags", "origin"], in: root, timeout: 60)
            fetched = fetch.succeeded
            if !fetch.succeeded {
                githubStatus = StoplightStatus.worst([githubStatus, .yellow])
                findings.append(Finding(
                    kind: .github,
                    status: .yellow,
                    title: "GitHub could not be refreshed",
                    detail: fetch.timedOut ? "The fetch timed out. Cached remote information is shown." : cleanError(fetch)
                ))
            }
        } else {
            githubStatus = .red
            findings.append(Finding(
                kind: .github,
                status: .red,
                title: "No origin remote",
                detail: "RepoWatch cannot compare this project with GitHub until an origin remote is configured."
            ))
        }

        let worktree = await git(["status", "--porcelain=v1", "--untracked-files=all"], in: root)
        let changeCounts = parseWorktree(worktree.stdout)
        if !worktree.succeeded {
            localStatus = .red
            findings.append(Finding(
                kind: .git,
                status: .red,
                title: "Working tree could not be verified",
                detail: cleanError(worktree)
            ))
        }
        if changeCounts.modified > 0 {
            localStatus = StoplightStatus.worst([localStatus, .yellow])
            findings.append(Finding(
                kind: .git,
                status: .yellow,
                title: "Local files changed",
                detail: "\(changeCounts.modified) tracked file\(changeCounts.modified == 1 ? " is" : "s are") modified or staged. RepoWatch did not alter them."
            ))
        }
        if changeCounts.untracked > 0 {
            localStatus = StoplightStatus.worst([localStatus, .yellow])
            findings.append(Finding(
                kind: .git,
                status: .yellow,
                title: "Untracked files",
                detail: "\(changeCounts.untracked) untracked file\(changeCounts.untracked == 1 ? " needs" : "s need") review before any future publish action."
            ))
        }

        let upstreamResult = await git(
            ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"],
            in: root
        )
        let upstreamName = upstreamResult.succeeded ? trimmedOrNil(upstreamResult.stdout) : nil
        var ahead = 0
        var behind = 0
        var upstreamSHA: String?

        if let upstreamName {
            let counts = await git(["rev-list", "--left-right", "--count", "HEAD...\(upstreamName)"], in: root)
            (ahead, behind) = parseAheadBehind(counts.stdout)
            upstreamSHA = trimmedOrNil((await git(["rev-parse", upstreamName], in: root)).stdout)

            if !counts.succeeded || upstreamSHA == nil {
                githubStatus = StoplightStatus.worst([githubStatus, .yellow])
                findings.append(Finding(
                    kind: .github,
                    status: .yellow,
                    title: "Synchronization could not be verified",
                    detail: !counts.succeeded ? cleanError(counts) : "The upstream revision could not be read."
                ))
            }

            if counts.succeeded && upstreamSHA != nil && ahead > 0 && behind > 0 {
                githubStatus = .red
                findings.append(Finding(
                    kind: .github,
                    status: .red,
                    title: "Branch histories diverged",
                    detail: "Local is \(ahead) commit\(ahead == 1 ? "" : "s") ahead and \(behind) behind \(upstreamName). This requires a deliberate merge or rebase."
                ))
            } else if counts.succeeded && upstreamSHA != nil && ahead > 0 {
                githubStatus = StoplightStatus.worst([githubStatus, .yellow])
                findings.append(Finding(
                    kind: .github,
                    status: .yellow,
                    title: "Local commits are not on GitHub",
                    detail: "\(ahead) commit\(ahead == 1 ? " is" : "s are") ahead of \(upstreamName)."
                ))
            } else if counts.succeeded && upstreamSHA != nil && behind > 0 {
                githubStatus = StoplightStatus.worst([githubStatus, .yellow])
                findings.append(Finding(
                    kind: .github,
                    status: .yellow,
                    title: "GitHub has newer commits",
                    detail: "This branch is \(behind) commit\(behind == 1 ? "" : "s") behind \(upstreamName)."
                ))
            } else if counts.succeeded && upstreamSHA != nil && fetched {
                findings.append(Finding(
                    kind: .github,
                    status: .green,
                    title: "GitHub is synchronized",
                    detail: "HEAD matches \(upstreamName)."
                ))
            }
        } else {
            githubStatus = StoplightStatus.worst([githubStatus, .yellow])
            findings.append(Finding(
                kind: .github,
                status: .yellow,
                title: "No upstream branch",
                detail: "The current branch is not tracking a remote branch, so commit synchronization cannot be verified."
            ))
        }

        if remoteURL?.localizedCaseInsensitiveContains("github.com") == true,
           let pullRequest = await gitHubWorkflow.currentPullRequest(at: root) {
            githubStatus = StoplightStatus.worst([githubStatus, pullRequest.status])
            findings.append(pullRequest)
        }
        if let remoteURL, remoteURL.localizedCaseInsensitiveContains("github.com") {
            let accessFindings = await gitHubWorkflow.accessAndProtection(remoteURL: remoteURL, branch: branch.isEmpty ? nil : branch, at: root)
            for finding in accessFindings {
                githubStatus = StoplightStatus.worst([githubStatus, finding.status])
                findings.append(finding)
            }
        }

        if safetyState.characteristics.contains("Uses submodules") {
            let submodules = await git(["submodule", "status", "--recursive"], in: root, timeout: 45)
            if !submodules.succeeded || submodules.stdout.split(separator: "\n").contains(where: { $0.first == "-" || $0.first == "+" || $0.first == "U" }) {
                localStatus = StoplightStatus.worst([localStatus, .yellow])
                findings.append(Finding(kind: .git, status: .yellow, title: "Submodules need review", detail: submodules.succeeded ? submodules.stdout.trimmed : cleanError(submodules)))
            }
        }
        if safetyState.characteristics.contains("Uses Git LFS") {
            let lfs = await git(["lfs", "env"], in: root, timeout: 20)
            if !lfs.succeeded {
                localStatus = StoplightStatus.worst([localStatus, .yellow])
                findings.append(Finding(kind: .git, status: .yellow, title: "Git LFS is unavailable", detail: "This repository uses Git LFS, but its Git extension could not be verified."))
            }
        }

        let localIntegration = IntegrationResult(
            kind: .git,
            status: localStatus,
            title: localStatus == .green ? "Working tree is clean" : "Local changes need review",
            detail: "\(changeCounts.modified) modified · \(changeCounts.untracked) untracked",
            isActive: true
        )
        let githubIntegration = IntegrationResult(
            kind: .github,
            status: githubStatus,
            title: remoteURL == nil ? "Not connected" : (fetched ? "Compared with GitHub" : "Using cached GitHub state"),
            detail: remoteURL ?? "No origin remote configured",
            isActive: remoteURL != nil
        )

        let expectedUpstreamSHA = upstreamSHA
        let expectedUpstreamBranch = branch.isEmpty ? nil : branch
        async let vercelResult = repository.checkVercel
            ? scanVercel(
                at: root,
                expectedSHA: expectedUpstreamSHA,
                expectedBranch: expectedUpstreamBranch
            )
            : inactive(.vercel, title: "Vercel check disabled")
        async let supabaseResult = repository.checkSupabase
            ? scanSupabase(at: root)
            : inactive(.supabase, title: "Supabase check disabled")

        let extended = await [vercelResult, supabaseResult]
        let activeExtended = extended.filter(\.isActive)
        let overall = StoplightStatus.worst([localStatus, githubStatus] + activeExtended.map(\.status))
        findings.append(contentsOf: activeExtended.compactMap { result in
            guard result.status != .green else { return nil }
            return Finding(
                kind: result.kind,
                status: result.status,
                title: result.title,
                detail: result.detail
            )
        })

        let summary = summaryText(
            status: overall,
            modified: changeCounts.modified,
            untracked: changeCounts.untracked,
            ahead: ahead,
            behind: behind,
            integrations: activeExtended
        )
        let recommendations = DeterministicRecommendationEngine.analyzeGitRepository(
            root: root,
            porcelainStatus: worktree.stdout
        )

        return RepositorySnapshot(
            repositoryID: repository.id,
            scannedAt: Date(),
            status: overall,
            summary: summary,
            branch: branch.isEmpty ? nil : branch,
            remoteURL: remoteURL,
            headSHA: headSHA,
            upstreamSHA: upstreamSHA,
            aheadCount: ahead,
            behindCount: behind,
            modifiedCount: changeCounts.modified,
            untrackedCount: changeCounts.untracked,
            findings: findings.sorted { $0.status.severity > $1.status.severity },
            integrations: [localIntegration, githubIntegration] + extended,
            recommendations: recommendations
        )
    }

    private func scanVercel(
        at root: String,
        expectedSHA: String?,
        expectedBranch: String?
    ) async -> IntegrationResult {
        let projectFile = URL(fileURLWithPath: root)
            .appendingPathComponent(".vercel/project.json")
        guard FileManager.default.fileExists(atPath: projectFile.path) else {
            return inactive(.vercel, title: "No Vercel project detected")
        }

        guard await runner.isAvailable("vercel") else {
            return IntegrationResult(
                kind: .vercel,
                status: .yellow,
                title: "Vercel CLI unavailable",
                detail: "Install and sign in to the Vercel CLI to compare production with GitHub.",
                isActive: true
            )
        }

        guard
            let data = try? Data(contentsOf: projectFile),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let projectID = object["projectId"] as? String
        else {
            return IntegrationResult(
                kind: .vercel,
                status: .red,
                title: "Invalid Vercel project link",
                detail: ".vercel/project.json does not contain a projectId.",
                isActive: true
            )
        }

        var endpoint = "/v6/deployments?projectId=\(projectID)&target=production&limit=1"
        if let teamID = object["orgId"] as? String {
            endpoint += "&teamId=\(teamID)"
        }
        let response = await runner.run(
            "vercel",
            arguments: ["api", endpoint, "--raw", "--cwd", root, "--non-interactive"],
            in: root,
            timeout: 45
        )
        guard response.succeeded else {
            return IntegrationResult(
                kind: .vercel,
                status: .yellow,
                title: "Vercel could not be checked",
                detail: cleanError(response),
                isActive: true
            )
        }

        guard
            let data = response.stdout.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let deployments = json["deployments"] as? [[String: Any]],
            let deployment = deployments.first
        else {
            return IntegrationResult(
                kind: .vercel,
                status: .yellow,
                title: "No production deployment found",
                detail: "The linked Vercel project has no production deployment RepoWatch can compare.",
                isActive: true
            )
        }

        let state = (deployment["readyState"] as? String)
            ?? (deployment["state"] as? String)
            ?? "UNKNOWN"
        let metadata = deployment["meta"] as? [String: Any]
        let deployedSHA = metadata?["githubCommitSha"] as? String
        let deployedBranch = metadata?["githubCommitRef"] as? String
        return IntegrationStatusClassifier.vercelDeployment(
            state: state,
            expectedSHA: expectedSHA,
            expectedBranch: expectedBranch,
            deployedSHA: deployedSHA,
            deployedBranch: deployedBranch
        )
    }

    private func scanSupabase(at root: String) async -> IntegrationResult {
        let supabaseDirectory = URL(fileURLWithPath: root).appendingPathComponent("supabase")
        let config = supabaseDirectory.appendingPathComponent("config.toml")
        let migrations = supabaseDirectory.appendingPathComponent("migrations")
        let detected = FileManager.default.fileExists(atPath: config.path)
            || FileManager.default.fileExists(atPath: migrations.path)
        guard detected else {
            return inactive(.supabase, title: "No Supabase project detected")
        }

        let projectRef = supabaseDirectory.appendingPathComponent(".temp/project-ref")
        guard FileManager.default.fileExists(atPath: projectRef.path) else {
            return IntegrationStatusClassifier.supabaseNotLinked
        }

        guard await runner.isAvailable("supabase") else {
            return IntegrationStatusClassifier.supabaseCLIUnavailable
        }

        let result = await runner.run(
            "supabase",
            arguments: ["migration", "list", "--linked"],
            in: root,
            timeout: 60
        )
        guard result.succeeded else {
            return IntegrationResult(
                kind: .supabase,
                status: .yellow,
                title: "Supabase could not be checked",
                detail: cleanError(result),
                isActive: true
            )
        }

        let mismatch = parseMigrationList(result.stdout)
        if mismatch.remoteOnly > 0 {
            return IntegrationResult(
                kind: .supabase,
                status: .red,
                title: "Remote-only database migrations",
                detail: "\(mismatch.remoteOnly) migration\(mismatch.remoteOnly == 1 ? " exists" : "s exist") remotely but not locally. Review database history before changing it.",
                isActive: true
            )
        }
        if mismatch.localOnly > 0 {
            return IntegrationResult(
                kind: .supabase,
                status: .yellow,
                title: "Database migrations are pending",
                detail: "\(mismatch.localOnly) local migration\(mismatch.localOnly == 1 ? " has" : "s have") not been applied to the linked Supabase project.",
                isActive: true
            )
        }
        return IntegrationResult(
            kind: .supabase,
            status: .green,
            title: "Database migrations match",
            detail: "Local and linked Supabase migration histories are aligned.",
            isActive: true
        )
    }

    private func git(
        _ arguments: [String],
        in root: String,
        timeout: TimeInterval = 20
    ) async -> CommandResult {
        await runner.run("git", arguments: arguments, in: root, timeout: timeout)
    }

    private func snapshot(
        _ repository: RepositoryRecord,
        status: StoplightStatus,
        summary: String,
        findings: [Finding],
        recommendations: [RepositoryRecommendation] = []
    ) -> RepositorySnapshot {
        RepositorySnapshot(
            repositoryID: repository.id,
            scannedAt: Date(),
            status: status,
            summary: summary,
            branch: nil,
            remoteURL: nil,
            headSHA: nil,
            upstreamSHA: nil,
            aheadCount: 0,
            behindCount: 0,
            modifiedCount: 0,
            untrackedCount: 0,
            findings: findings,
            integrations: [],
            recommendations: recommendations
        )
    }

    private func nestedRepositoryRecommendations(in selectedPath: String) async -> [RepositoryRecommendation] {
        let root = URL(fileURLWithPath: selectedPath, isDirectory: true).standardizedFileURL
        let candidates = nestedGitDirectories(below: root, remainingDepth: 2)
        var recommendations: [RepositoryRecommendation] = []

        for candidate in candidates.sorted(by: { $0.path < $1.path }) {
            let topLevel = await git(["rev-parse", "--show-toplevel"], in: candidate.path)
            guard topLevel.succeeded else { continue }
            let actualRoot = topLevel.stdout.trimmed
            let origin = await git(["remote", "get-url", "origin"], in: actualRoot)
            let remote = origin.succeeded ? origin.stdout.trimmed : "No origin remote is configured"
            let name = URL(fileURLWithPath: actualRoot).lastPathComponent
            recommendations.append(RepositoryRecommendation(
                id: "nested-repository:\(actualRoot)",
                kind: .nestedRepository,
                title: "Monitor \(name) instead",
                detail: origin.succeeded
                    ? "This nested Git repository is connected to \(remote). Replace only the monitored folder; no project files will move."
                    : "This nested folder is a valid Git repository. Replace only the monitored folder; no project files will move.",
                targetPath: actualRoot,
                pattern: nil
            ))
        }
        var seen: Set<String> = []
        return recommendations
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.title < $1.title }
    }

    private func nestedGitDirectories(below directory: URL, remainingDepth: Int) -> [URL] {
        guard remainingDepth > 0,
              let children = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }

        let skipped = Set(["node_modules", ".build", "dist", "DerivedData", "Pods", "vendor"])
        var matches: [URL] = []
        for child in children {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  !skipped.contains(child.lastPathComponent) else { continue }
            if FileManager.default.fileExists(atPath: child.appendingPathComponent(".git").path) {
                matches.append(child)
            } else {
                matches.append(contentsOf: nestedGitDirectories(below: child, remainingDepth: remainingDepth - 1))
            }
        }
        return matches
    }

    private func inactive(_ kind: CheckKind, title: String) -> IntegrationResult {
        IntegrationResult(
            kind: kind,
            status: .unknown,
            title: title,
            detail: "",
            isActive: false
        )
    }

    private func parseWorktree(_ output: String) -> (modified: Int, untracked: Int) {
        output.split(separator: "\n").reduce(into: (modified: 0, untracked: 0)) { counts, line in
            if line.hasPrefix("??") {
                counts.untracked += 1
            } else if line.count >= 2 {
                counts.modified += 1
            }
        }
    }

    private func parseAheadBehind(_ output: String) -> (Int, Int) {
        let parts = output.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
        guard parts.count >= 2 else { return (0, 0) }
        return (Int(parts[0]) ?? 0, Int(parts[1]) ?? 0)
    }

    private func parseMigrationList(_ output: String) -> (localOnly: Int, remoteOnly: Int) {
        var localOnly = 0
        var remoteOnly = 0
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let columns = line.split(separator: "│", omittingEmptySubsequences: false)
            guard columns.count >= 2 else { continue }
            let local = columns[0].trimmingCharacters(in: .whitespaces)
            let remote = columns[1].trimmingCharacters(in: .whitespaces)
            let localIsVersion = local.count >= 12 && local.allSatisfy(\.isNumber)
            let remoteIsVersion = remote.count >= 12 && remote.allSatisfy(\.isNumber)
            if localIsVersion && !remoteIsVersion { localOnly += 1 }
            if remoteIsVersion && !localIsVersion { remoteOnly += 1 }
        }
        return (localOnly, remoteOnly)
    }

    private func summaryText(
        status: StoplightStatus,
        modified: Int,
        untracked: Int,
        ahead: Int,
        behind: Int,
        integrations: [IntegrationResult]
    ) -> String {
        if status == .green { return "Local, GitHub, and enabled deployment checks are aligned" }
        var parts: [String] = []
        if modified > 0 { parts.append("\(modified) modified") }
        if untracked > 0 { parts.append("\(untracked) untracked") }
        if ahead > 0 { parts.append("\(ahead) ahead") }
        if behind > 0 { parts.append("\(behind) behind") }
        parts.append(contentsOf: integrations.filter { $0.status.severity >= StoplightStatus.yellow.severity }.map(\.title))
        return parts.isEmpty ? status.label : parts.joined(separator: " · ")
    }

    private func trimmedOrNil(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func cleanError(_ result: CommandResult) -> String {
        if result.timedOut { return "The command timed out." }
        let raw = result.stderr.isEmpty ? result.stdout : result.stderr
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "The command exited with status \(result.exitCode)." : cleaned
    }
}

enum IntegrationStatusClassifier {
    static func vercelDeployment(
        state: String,
        expectedSHA: String?,
        expectedBranch: String?,
        deployedSHA: String?,
        deployedBranch: String?
    ) -> IntegrationResult {
        let normalizedState = state.uppercased()
        if ["ERROR", "CANCELED"].contains(normalizedState) {
            return IntegrationResult(
                kind: .vercel,
                status: .red,
                title: "Production deployment failed",
                detail: "The latest production deployment is \(state.lowercased()).",
                isActive: true
            )
        }

        let currentBranch = normalizedBranch(expectedBranch)
        let productionBranch = normalizedBranch(deployedBranch)
        if let currentBranch, let productionBranch, currentBranch != productionBranch {
            let ready = normalizedState == "READY"
            return IntegrationResult(
                kind: .vercel,
                status: ready ? .green : .yellow,
                title: ready
                    ? "Production is ready on \(productionBranch)"
                    : "Production is \(state.lowercased()) on \(productionBranch)",
                detail: "Current branch \(currentBranch) is not the production branch, so RepoWatch did not compare their commit SHAs.",
                isActive: true
            )
        }

        if let expectedSHA, let deployedSHA {
            if expectedSHA == deployedSHA {
                return IntegrationResult(
                    kind: .vercel,
                    status: .green,
                    title: "Production matches GitHub",
                    detail: "Vercel is ready at \(shortSHA(deployedSHA)).",
                    isActive: true
                )
            }
            let branchDescription = currentBranch.map { " on \($0)" } ?? ""
            return IntegrationResult(
                kind: .vercel,
                status: .yellow,
                title: "Production is behind GitHub",
                detail: "Production\(branchDescription) is at \(shortSHA(deployedSHA)); GitHub is at \(shortSHA(expectedSHA)).",
                isActive: true
            )
        }

        return IntegrationResult(
            kind: .vercel,
            status: normalizedState == "READY" ? .green : .yellow,
            title: normalizedState == "READY" ? "Production is ready" : "Production is \(state.lowercased())",
            detail: "Deployment health is known, but Git commit metadata was unavailable for comparison.",
            isActive: true
        )
    }

    static let supabaseNotLinked = IntegrationResult(
        kind: .supabase,
        status: .unknown,
        title: "Supabase project is not linked",
        detail: "Local Supabase files were detected, but no linked project reference exists. Remote migration history was not checked.",
        isActive: true
    )

    static let supabaseCLIUnavailable = IntegrationResult(
        kind: .supabase,
        status: .unknown,
        title: "Supabase CLI unavailable",
        detail: "The project is linked, but the Supabase CLI is unavailable. Remote migration history was not checked.",
        isActive: true
    )

    private static func normalizedBranch(_ branch: String?) -> String? {
        guard var branch, !branch.isEmpty else { return nil }
        for prefix in ["refs/heads/", "refs/remotes/", "origin/"] where branch.hasPrefix(prefix) {
            branch.removeFirst(prefix.count)
        }
        return branch
    }

    private static func shortSHA(_ sha: String) -> String {
        String(sha.prefix(8))
    }
}
