import Foundation

struct LocalGitHubConnectionPreview: Sendable {
    let repositoryID: UUID
    let localPath: String
    let remote: GitHubRepository
    let branchName: String
    let initializesGit: Bool
    let localEntryCount: Int
    let canConnect: Bool
    let blocker: String?

    var title: String {
        initializesGit ? "Initialize Git and add origin" : "Add GitHub as origin"
    }

    var consequence: String {
        let setup = initializesGit
            ? "RepoWatch will create local Git metadata on branch \(branchName) and add the GitHub repository as origin."
            : "RepoWatch will add the GitHub repository as the origin remote for this existing local Git repository."
        return "\(setup) No files will be staged, committed, or uploaded."
    }
}

struct LocalGitHubConnectionResult: Sendable {
    let succeeded: Bool
    let title: String
    let detail: String
}

struct LocalGitHubConnectionService: Sendable {
    private let runner = CommandRunner()

    func prepare(
        local repository: RepositoryRecord,
        remote: GitHubRepository
    ) async -> LocalGitHubConnectionPreview {
        let path = repository.path
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue else {
            return blocked(repository, remote: remote, reason: "The local folder does not exist or is not a directory.")
        }
        guard !remote.isArchived else {
            return blocked(repository, remote: remote, reason: "Archived GitHub repositories cannot be connected.")
        }
        guard remote.isEmpty else {
            return blocked(repository, remote: remote, reason: "This GitHub repository already contains history. Clone it into a new folder instead of attaching it to an unrelated local project.")
        }

        let gitCheck = await git(["rev-parse", "--is-inside-work-tree"], in: path)
        let hasGit = gitCheck.succeeded && gitCheck.stdout.trimmed == "true"
        var branch = remote.defaultBranchName ?? "main"

        if hasGit {
            let origin = await git(["remote", "get-url", "origin"], in: path)
            if origin.succeeded {
                return blocked(repository, remote: remote, reason: "This local repository already has an origin remote: \(origin.stdout.trimmed)")
            }
            let branchResult = await git(["branch", "--show-current"], in: path)
            if !branchResult.stdout.trimmed.isEmpty {
                branch = branchResult.stdout.trimmed
            } else {
                let symbolic = await git(["symbolic-ref", "--short", "HEAD"], in: path)
                if symbolic.succeeded, !symbolic.stdout.trimmed.isEmpty {
                    branch = symbolic.stdout.trimmed
                }
            }
        }

        let entries = (try? FileManager.default.contentsOfDirectory(atPath: path))?
            .filter { $0 != ".git" }.count ?? 0
        return LocalGitHubConnectionPreview(
            repositoryID: repository.id,
            localPath: path,
            remote: remote,
            branchName: branch,
            initializesGit: !hasGit,
            localEntryCount: entries,
            canConnect: true,
            blocker: nil
        )
    }

    func connect(_ preview: LocalGitHubConnectionPreview) async -> LocalGitHubConnectionResult {
        guard preview.canConnect else {
            return LocalGitHubConnectionResult(succeeded: false, title: "Connection blocked", detail: preview.blocker ?? "Review the connection preview.")
        }

        let remoteState = await git(
            ["ls-remote", "--heads", "--tags", preview.remote.url],
            in: preview.localPath,
            timeout: 60
        )
        guard remoteState.succeeded else {
            return failed("GitHub could not be rechecked", remoteState)
        }
        guard remoteState.stdout.trimmed.isEmpty else {
            return LocalGitHubConnectionResult(
                succeeded: false,
                title: "GitHub repository is no longer empty",
                detail: "The remote changed after the preview. RepoWatch made no changes; clone the repository instead."
            )
        }

        let gitCheck = await git(["rev-parse", "--is-inside-work-tree"], in: preview.localPath)
        let hasGitNow = gitCheck.succeeded && gitCheck.stdout.trimmed == "true"
        let expectedGitState = !preview.initializesGit
        guard hasGitNow == expectedGitState else {
            return LocalGitHubConnectionResult(
                succeeded: false,
                title: "Local repository state changed",
                detail: "The folder's Git state changed after the preview. RepoWatch refused the connection; prepare a fresh preview."
            )
        }

        if preview.initializesGit {
            let initialization = await git(["init", "-b", preview.branchName], in: preview.localPath)
            guard initialization.succeeded else { return failed("Git initialization failed", initialization) }
        }

        let origin = await git(["remote", "add", "origin", preview.remote.url], in: preview.localPath)
        guard origin.succeeded else { return failed("Origin could not be added", origin) }

        return LocalGitHubConnectionResult(
            succeeded: true,
            title: "Connected to GitHub",
            detail: "\(preview.remote.nameWithOwner) is now origin. Review files, add only the intended ones, create the initial commit, and preview the initial push."
        )
    }

    private func blocked(
        _ repository: RepositoryRecord,
        remote: GitHubRepository,
        reason: String
    ) -> LocalGitHubConnectionPreview {
        LocalGitHubConnectionPreview(
            repositoryID: repository.id,
            localPath: repository.path,
            remote: remote,
            branchName: remote.defaultBranchName ?? "main",
            initializesGit: false,
            localEntryCount: 0,
            canConnect: false,
            blocker: reason
        )
    }

    private func failed(_ title: String, _ result: CommandResult) -> LocalGitHubConnectionResult {
        LocalGitHubConnectionResult(succeeded: false, title: title, detail: errorText(result))
    }

    private func errorText(_ result: CommandResult) -> String {
        if result.timedOut { return "The command timed out." }
        let value = (result.stderr.isEmpty ? result.stdout : result.stderr).trimmed
        return value.isEmpty ? "The command exited with status \(result.exitCode)." : value
    }

    private func git(_ arguments: [String], in root: String, timeout: TimeInterval = 30) async -> CommandResult {
        await runner.run("git", arguments: arguments, in: root, timeout: timeout)
    }
}
