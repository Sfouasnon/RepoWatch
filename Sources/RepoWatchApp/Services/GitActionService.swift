import Foundation

struct GitActionService: Sendable {
    private let runner = CommandRunner()
    private let safety = GitSafetyService()
    private let coordinator = RepositoryOperationCoordinator.shared

    func prepare(
        _ action: GitActionKind,
        for repository: RepositoryRecord,
        targetBranch: String? = nil
    ) async -> GitActionPreview {
        await coordinator.withExclusiveAccess(to: repository.path) {
            var preview = await prepareUnlocked(action, for: repository, targetBranch: targetBranch)
            if preview.action.isConsequential {
                preview.stateFingerprint = await safety.fingerprint(repository.path)
            }
            if preview.action == .stage || preview.action == .commit {
                preview.warnings = await changeWarnings(for: preview.files, in: repository.path)
                let state = await safety.inspect(repository.path)
                if state.characteristics.contains("Git hooks configured") {
                    preview.warnings.append("Git hooks are configured. Hooks may run local programs during this action.")
                }
                if state.characteristics.contains("Custom Git filters configured") {
                    preview.warnings.append("Custom Git filters are configured. Adding or checking out files may run local filter programs.")
                }
            }
            return preview
        }
    }

    private func prepareUnlocked(
        _ action: GitActionKind,
        for repository: RepositoryRecord,
        targetBranch: String? = nil
    ) async -> GitActionPreview {
        let root = repository.path
        let branchResult = await git(["branch", "--show-current"], in: root)
        let branch = branchResult.stdout.trimmed
        let head = await repositoryRevision(in: root, branch: branch)
        let hasCommit = !head.hasPrefix("unborn:")

        guard branchResult.succeeded, !branch.isEmpty else {
            return blocked(
                action,
                repository: repository,
                title: "Git action unavailable",
                reason: "RepoWatch could not identify a normal checked-out branch."
            )
        }

        let worktreeFiles = await changedFiles(in: root)
        let stagedFiles = await stagedFiles(in: root)
        let branches = await availableBranches(in: root, excluding: branch)

        switch action {
        case .status:
            let status = await git(["status", "--short", "--branch"], in: root)
            let stat = hasCommit
                ? await git(["diff", "--stat", "HEAD"], in: root)
                : await git(["diff", "--cached", "--stat"], in: root)
            let patch = hasCommit
                ? await git(["diff", "--no-ext-diff", "--no-color", "HEAD"], in: root, timeout: 60)
                : await git(["diff", "--cached", "--no-ext-diff", "--no-color"], in: root, timeout: 60)
            let review = [stat.stdout.trimmed, String(patch.stdout.prefix(120_000))].filter { !$0.isEmpty }.joined(separator: "\n\n")
            return GitActionPreview(
                action: action,
                repositoryID: repository.id,
                headSHA: head,
                targetSHA: nil,
                remoteSHA: nil,
                currentBranch: branch,
                title: "Current repository status",
                summary: status.stdout.trimmed.isEmpty ? "Working tree is clean" : status.stdout.trimmed,
                consequence: "This is a read-only view. Closing it changes nothing.",
                files: Array(Set(worktreeFiles + stagedFiles)).sorted(),
                commits: [],
                diffStat: review,
                availableBranches: branches,
                suggestedBaseBranch: nil,
                canExecute: false,
                blocker: nil
            )

        case .locks:
            let state = await safety.inspect(root)
            let recoverable = state.locks.filter(\.canAttemptRecovery)
            let details = state.locks.map(\.summary)
            let blocker: String?
            if state.locks.isEmpty {
                blocker = "No Git lock files were found."
            } else if recoverable.isEmpty {
                blocker = "No lock is currently eligible for safe recovery. Active or recently changed locks must be left in place."
            } else {
                blocker = nil
            }
            return GitActionPreview(
                action: .locks,
                repositoryID: repository.id,
                headSHA: head,
                targetSHA: nil,
                remoteSHA: nil,
                currentBranch: branch,
                title: state.locks.isEmpty ? "No Git locks found" : "Review Git lock ownership",
                summary: details.joined(separator: "\n"),
                consequence: "Only selected locks that remain unchanged, are at least five minutes old, and are not open by a visible process will be removed.",
                files: recoverable.map(\.displayPath),
                commits: details,
                diffStat: "",
                availableBranches: branches,
                suggestedBaseBranch: nil,
                canExecute: blocker == nil,
                blocker: blocker
            )

        case .stage:
            let unstaged = await unstagedAndUntrackedFiles(in: root)
            return GitActionPreview(
                action: action,
                repositoryID: repository.id,
                headSHA: head,
                targetSHA: nil,
                remoteSHA: nil,
                currentBranch: branch,
                title: "Choose exactly what to add",
                summary: "\(unstaged.count) unstaged or untracked file\(unstaged.count == 1 ? "" : "s")",
                consequence: "Selected files will be added to Git's staging area. No commit or push will occur.",
                files: unstaged,
                commits: [],
                diffStat: "",
                availableBranches: branches,
                suggestedBaseBranch: nil,
                canExecute: !unstaged.isEmpty,
                blocker: unstaged.isEmpty ? "There are no unstaged or untracked files to add." : nil
            )

        case .commit:
            let identity = await git(["var", "GIT_AUTHOR_IDENT"], in: root)
            guard identity.succeeded else {
                return blocked(.commit, repository: repository, head: head, branch: branch, title: "Git identity required", reason: "Configure user.name and user.email before committing. \(errorText(identity))", branches: branches)
            }
            let diff = await git(["diff", "--cached", "--stat"], in: root)
            return GitActionPreview(
                action: action,
                repositoryID: repository.id,
                headSHA: head,
                targetSHA: nil,
                remoteSHA: nil,
                currentBranch: branch,
                title: "Commit staged changes",
                summary: "\(stagedFiles.count) staged file\(stagedFiles.count == 1 ? "" : "s") on \(branch)",
                consequence: "A new local commit will be created from only the currently staged files. Nothing will be pushed.",
                files: stagedFiles,
                commits: [],
                diffStat: diff.stdout.trimmed,
                availableBranches: branches,
                suggestedBaseBranch: nil,
                canExecute: !stagedFiles.isEmpty,
                blocker: stagedFiles.isEmpty ? "Stage at least one intended file before committing." : nil
            )

        case .push:
            guard hasCommit else {
                return blocked(.push, repository: repository, head: head, branch: branch, title: "Initial commit required", reason: "Add the intended files and create the first local commit before publishing this repository.")
            }
            return await preparePush(repository: repository, head: head, branch: branch, branches: branches)

        case .fastForward:
            guard hasCommit else {
                return blocked(.fastForward, repository: repository, head: head, branch: branch, title: "Initial commit required", reason: "A branch with history is required before it can be updated.")
            }
            return await prepareFastForward(repository: repository, head: head, branch: branch, branches: branches, worktreeFiles: worktreeFiles)

        case .branch:
            return GitActionPreview(
                action: action,
                repositoryID: repository.id,
                headSHA: head,
                targetSHA: nil,
                remoteSHA: nil,
                currentBranch: branch,
                title: "Create or switch branches",
                summary: worktreeFiles.isEmpty ? "Working tree is clean" : "Working tree contains \(worktreeFiles.count) changed file(s)",
                consequence: worktreeFiles.isEmpty
                    ? "Create a new branch or switch to an existing local branch."
                    : "Creating a new branch will carry these local changes onto it. Switching to an existing branch remains blocked until the working tree is clean.",
                files: worktreeFiles,
                commits: [],
                diffStat: "",
                availableBranches: branches.filter { !$0.hasPrefix("origin/") },
                suggestedBaseBranch: nil,
                canExecute: true,
                blocker: nil
            )

        case .merge, .squash:
            guard hasCommit else {
                return blocked(action, repository: repository, head: head, branch: branch, title: "Initial commit required", reason: "Create the first local commit before merging branches.", branches: branches)
            }
            return await prepareMerge(
                action: action,
                repository: repository,
                head: head,
                branch: branch,
                branches: branches,
                worktreeFiles: worktreeFiles,
                targetBranch: targetBranch
            )

        case .pullRequest:
            guard hasCommit else {
                return blocked(.pullRequest, repository: repository, head: head, branch: branch, title: "Initial commit required", reason: "Create and publish the first commit before opening a pull request.", branches: branches)
            }
            return await preparePullRequest(
                repository: repository,
                head: head,
                branch: branch,
                branches: branches
            )
        }
    }

    func execute(
        preview: GitActionPreview,
        input: GitActionInput,
        repository: RepositoryRecord
    ) async -> GitActionResult {
        await coordinator.withExclusiveAccess(to: repository.path) {
            await executeUnlocked(preview: preview, input: input, repository: repository)
        }
    }

    private func executeUnlocked(
        preview: GitActionPreview,
        input: GitActionInput,
        repository: RepositoryRecord
    ) async -> GitActionResult {
        let branch = (await git(["branch", "--show-current"], in: repository.path)).stdout.trimmed
        let currentHead = await repositoryRevision(in: repository.path, branch: branch)
        guard currentHead == preview.headSHA else {
            return GitActionResult(
                succeeded: false,
                title: "Repository changed",
                detail: "HEAD changed after the preview. RepoWatch refused the action; review a fresh preview."
            )
        }
        if preview.action.isConsequential, let expected = preview.stateFingerprint {
            let current = await safety.fingerprint(repository.path)
            guard current == expected else {
                return GitActionResult(succeeded: false, title: "Repository changed", detail: "Files, staging, or repository state changed after the preview. RepoWatch refused the action; review a fresh preview.")
            }
        }

        if preview.action != .locks {
            let state = await safety.inspect(repository.path)
            if !state.locks.isEmpty {
                return GitActionResult(succeeded: false, title: "Git repository is locked", detail: state.locks.map(\.summary).joined(separator: "\n"))
            }
            if !state.operationsInProgress.isEmpty, preview.action != .status {
                return GitActionResult(succeeded: false, title: "Git operation in progress", detail: "Finish or abort \(state.operationsInProgress.joined(separator: ", ")) before running this action.")
            }
        }

        switch preview.action {
        case .status:
            return GitActionResult(succeeded: true, title: "No changes made", detail: "Status was read only.")
        case .locks:
            let result = await safety.recoverLocks(input.selectedFiles, in: repository.path)
            return GitActionResult(succeeded: result.succeeded, title: result.title, detail: result.detail)
        case .stage:
            return await executeStage(preview: preview, input: input, repository: repository)
        case .commit:
            return await executeCommit(preview: preview, input: input, repository: repository)
        case .push:
            return await executePush(preview: preview, repository: repository)
        case .branch:
            return await executeBranch(preview: preview, input: input, repository: repository)
        case .merge, .squash:
            return await executeMerge(preview: preview, input: input, repository: repository)
        case .pullRequest:
            return await executePullRequest(preview: preview, input: input, repository: repository)
        case .fastForward:
            let result = await git(["merge", "--ff-only", "@{upstream}"], in: repository.path, timeout: 120)
            return actionResult(result, successTitle: "Branch updated", successDetail: "\(preview.currentBranch) was fast-forwarded to its upstream without creating a merge commit.")
        }
    }

    private func prepareFastForward(
        repository: RepositoryRecord,
        head: String,
        branch: String,
        branches: [String],
        worktreeFiles: [String]
    ) async -> GitActionPreview {
        // Untracked files do not block a fast-forward: Git itself refuses the
        // update if an incoming file would overwrite an untracked one.
        let trackedChanges = nullSeparated((await git(["diff", "--name-only", "-z"], in: repository.path)).stdout)
        let staged = await stagedFiles(in: repository.path)
        guard trackedChanges.isEmpty, staged.isEmpty else {
            return blocked(.fastForward, repository: repository, head: head, branch: branch, title: "Modified files present", reason: "Commit or set aside modified or staged files before updating this branch. Untracked files never block an update.", branches: branches)
        }
        let fetch = await git(["fetch", "--quiet", "--no-tags", "origin"], in: repository.path, timeout: 60)
        guard fetch.succeeded else {
            return blocked(.fastForward, repository: repository, head: head, branch: branch, title: "GitHub refresh failed", reason: errorText(fetch), branches: branches)
        }
        let upstream = await git(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], in: repository.path)
        guard upstream.succeeded else {
            return blocked(.fastForward, repository: repository, head: head, branch: branch, title: "No upstream branch", reason: "Publish or configure an upstream branch before updating.", branches: branches)
        }
        let name = upstream.stdout.trimmed
        let counts = (await git(["rev-list", "--left-right", "--count", "HEAD...\(name)"], in: repository.path)).stdout
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
        let ahead = counts.first.flatMap { Int($0) } ?? 0
        let behind = counts.dropFirst().first.flatMap { Int($0) } ?? 0
        let blocker = ahead > 0 ? "Local and upstream history cannot be fast-forwarded safely." : (behind == 0 ? "This branch is already up to date." : nil)
        let commits = lines((await git(["log", "--oneline", "HEAD..\(name)"], in: repository.path)).stdout)
        return GitActionPreview(
            action: .fastForward,
            repositoryID: repository.id,
            headSHA: head,
            targetSHA: nil,
            remoteSHA: nil,
            currentBranch: branch,
            title: "Fast-forward \(branch)",
            summary: "\(behind) upstream commit(s) are ready to apply",
            consequence: "The local branch will move forward to \(name). Untracked files are preserved, and no merge commit, rebase, push, or force operation will occur.",
            files: [],
            commits: commits,
            diffStat: (await git(["diff", "--stat", "HEAD..\(name)"], in: repository.path)).stdout.trimmed,
            availableBranches: branches,
            suggestedBaseBranch: nil,
            canExecute: blocker == nil,
            blocker: blocker
        )
    }

    private func preparePush(
        repository: RepositoryRecord,
        head: String,
        branch: String,
        branches: [String]
    ) async -> GitActionPreview {
        let remoteState = await git(["ls-remote", "--heads", "--tags", "origin"], in: repository.path, timeout: 60)
        guard remoteState.succeeded else {
            return blocked(.push, repository: repository, head: head, branch: branch, title: "GitHub could not be verified", reason: errorText(remoteState))
        }
        let remoteIsEmpty = remoteState.stdout.trimmed.isEmpty

        if isProtectedBranch(branch) && !remoteIsEmpty {
            return blocked(
                .push,
                repository: repository,
                head: head,
                branch: branch,
                title: "Direct push blocked",
                reason: "RepoWatch does not directly push protected branches such as main, master, or release/*. Create a topic branch, commit and push it, then open a PR. The topic branch must later be merged for its changes to become part of main."
            )
        }

        let fetch = await git(["fetch", "--quiet", "--no-tags", "origin"], in: repository.path, timeout: 60)
        guard fetch.succeeded else {
            return blocked(.push, repository: repository, head: head, branch: branch, title: "GitHub refresh failed", reason: errorText(fetch))
        }

        let upstream = await git(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], in: repository.path)
        var ahead = 0
        var behind = 0
        var commits: [String] = []
        if upstream.succeeded {
            let name = upstream.stdout.trimmed
            let counts = (await git(["rev-list", "--left-right", "--count", "HEAD...\(name)"], in: repository.path)).stdout
                .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            ahead = counts.first.flatMap { Int($0) } ?? 0
            behind = counts.dropFirst().first.flatMap { Int($0) } ?? 0
            commits = lines((await git(["log", "--oneline", "\(name)..HEAD"], in: repository.path)).stdout)
        } else {
            commits = lines((await git(["log", "--oneline", "-10"], in: repository.path)).stdout)
        }

        let remoteSHA = await remoteBranchSHA(branch, in: repository.path)
        let blocker: String?
        if behind > 0 {
            blocker = "The remote branch is \(behind) commit(s) ahead of local. Resolve that difference before pushing."
        } else if upstream.succeeded && ahead == 0 {
            blocker = "There are no local commits to push."
        } else {
            blocker = nil
        }

        return GitActionPreview(
            action: .push,
            repositoryID: repository.id,
            headSHA: head,
            targetSHA: nil,
            remoteSHA: remoteSHA,
            currentBranch: branch,
            title: remoteIsEmpty ? "Publish the initial \(branch) branch" : "Push \(branch) to origin",
            summary: remoteIsEmpty
                ? "The verified-empty GitHub repository will receive its first commit history"
                : (upstream.succeeded ? "\(ahead) commit(s) will be published" : "A new remote branch and upstream will be created"),
            consequence: remoteIsEmpty
                ? "This one-time bootstrap creates \(branch) on the empty GitHub repository. The push is non-force. Afterward, RepoWatch will protect \(branch) and require topic branches and pull requests for future changes."
                : "This publishes only \(branch) to GitHub. It does not change main; open and later merge a pull request to do that. The push is non-force and will be rejected if the remote branch moves.",
            files: [],
            commits: commits,
            diffStat: "",
            availableBranches: branches,
            suggestedBaseBranch: nil,
            canExecute: blocker == nil,
            blocker: blocker
        )
    }

    private func prepareMerge(
        action: GitActionKind,
        repository: RepositoryRecord,
        head: String,
        branch: String,
        branches: [String],
        worktreeFiles: [String],
        targetBranch: String?
    ) async -> GitActionPreview {
        guard worktreeFiles.isEmpty else {
            return blocked(action, repository: repository, head: head, branch: branch, title: "Clean working tree required", reason: "Commit or set aside local changes before previewing a merge.", branches: branches)
        }
        guard let targetBranch, !targetBranch.isEmpty else {
            return GitActionPreview(
                action: action,
                repositoryID: repository.id,
                headSHA: head,
                targetSHA: nil,
                remoteSHA: nil,
                currentBranch: branch,
                title: action == .merge ? "Choose a branch to merge" : "Choose a branch to squash",
                summary: "Current branch: \(branch)",
                consequence: "Select a source branch to generate the commit and file preview.",
                files: [],
                commits: [],
                diffStat: "",
                availableBranches: branches,
                suggestedBaseBranch: nil,
                canExecute: false,
                blocker: nil
            )
        }

        let targetResult = await git(["rev-parse", targetBranch], in: repository.path)
        guard targetResult.succeeded else {
            return blocked(action, repository: repository, head: head, branch: branch, title: "Branch not found", reason: errorText(targetResult), branches: branches)
        }
        let targetSHA = targetResult.stdout.trimmed
        let commits = lines((await git(["log", "--oneline", "HEAD..\(targetBranch)"], in: repository.path)).stdout)
        let diff = (await git(["diff", "--stat", "HEAD...\(targetBranch)"], in: repository.path)).stdout.trimmed
        let mergeTest = await git(["merge-tree", "--write-tree", "HEAD", targetBranch], in: repository.path)
        let blocker: String?
        if commits.isEmpty {
            blocker = "The selected branch has no commits to bring into \(branch)."
        } else if !mergeTest.succeeded {
            blocker = "Git predicts merge conflicts. RepoWatch will not start this merge.\n\n\(errorText(mergeTest))"
        } else {
            blocker = nil
        }

        let verb = action == .merge ? "merge" : "squash into one commit"
        return GitActionPreview(
            action: action,
            repositoryID: repository.id,
            headSHA: head,
            targetSHA: targetSHA,
            remoteSHA: nil,
            currentBranch: branch,
            title: "\(action == .merge ? "Merge" : "Squash") \(targetBranch) into \(branch)",
            summary: "\(commits.count) incoming commit(s)",
            consequence: "This will \(verb) the selected changes into \(branch). A local safety branch will be created first. Nothing will be pushed.",
            files: [],
            commits: commits,
            diffStat: diff,
            availableBranches: branches,
            suggestedBaseBranch: nil,
            canExecute: blocker == nil,
            blocker: blocker
        )
    }

    private func preparePullRequest(
        repository: RepositoryRecord,
        head: String,
        branch: String,
        branches: [String]
    ) async -> GitActionPreview {
        guard await runner.isAvailable("gh") else {
            return blocked(.pullRequest, repository: repository, head: head, branch: branch, title: "GitHub CLI unavailable", reason: "Install and authenticate gh before creating pull requests.")
        }
        let auth = await runner.run("gh", arguments: ["auth", "status"], in: repository.path)
        guard auth.succeeded else {
            return blocked(.pullRequest, repository: repository, head: head, branch: branch, title: "GitHub authentication required", reason: errorText(auth))
        }

        let existing = await runner.run("gh", arguments: ["pr", "view", "--json", "url,state", "--jq", ".url + \" (\" + .state + \")\""], in: repository.path, timeout: 30)
        if existing.succeeded, !existing.stdout.trimmed.isEmpty {
            return blocked(.pullRequest, repository: repository, head: head, branch: branch, title: "Pull request already exists", reason: existing.stdout.trimmed, branches: branches)
        }

        let upstream = await git(["rev-parse", "@{upstream}"], in: repository.path)
        guard upstream.succeeded, upstream.stdout.trimmed == head else {
            return blocked(.pullRequest, repository: repository, head: head, branch: branch, title: "Push this branch first", reason: "Draft PR creation requires the current HEAD to already exist on its upstream branch.")
        }
        let baseResult = await runner.run(
            "gh",
            arguments: ["repo", "view", "--json", "defaultBranchRef", "--jq", ".defaultBranchRef.name"],
            in: repository.path
        )
        guard baseResult.succeeded, !baseResult.stdout.trimmed.isEmpty else {
            return blocked(.pullRequest, repository: repository, head: head, branch: branch, title: "Default branch unavailable", reason: errorText(baseResult))
        }
        let base = baseResult.stdout.trimmed
        let commits = lines((await git(["log", "--oneline", "origin/\(base)..HEAD"], in: repository.path)).stdout)
        let diff = (await git(["diff", "--stat", "origin/\(base)...HEAD"], in: repository.path)).stdout.trimmed
        let blocker = branch == base ? "Create a topic branch before opening a pull request." : (commits.isEmpty ? "There are no commits for a pull request against \(base)." : nil)

        return GitActionPreview(
            action: .pullRequest,
            repositoryID: repository.id,
            headSHA: head,
            targetSHA: nil,
            remoteSHA: upstream.stdout.trimmed,
            currentBranch: branch,
            title: "Open a draft pull request",
            summary: "\(commits.count) commit(s) from \(branch) into \(base)",
            consequence: "This creates a draft pull request on GitHub. It does not merge the branch.",
            files: [],
            commits: commits,
            diffStat: diff,
            availableBranches: branches,
            suggestedBaseBranch: base,
            canExecute: blocker == nil,
            blocker: blocker
        )
    }

    private func executeStage(preview: GitActionPreview, input: GitActionInput, repository: RepositoryRecord) async -> GitActionResult {
        let allowed = Set(preview.files)
        let selected = input.selectedFiles.filter { allowed.contains($0) }.sorted()
        guard !selected.isEmpty else {
            return GitActionResult(succeeded: false, title: "Nothing selected", detail: "Select at least one file to add.")
        }
        let result = await git(["add", "--"] + selected, in: repository.path)
        return actionResult(result, successTitle: "Files added", successDetail: "\(selected.count) file(s) are now staged. Nothing was committed or pushed.")
    }

    private func executeCommit(preview: GitActionPreview, input: GitActionInput, repository: RepositoryRecord) async -> GitActionResult {
        let message = input.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            return GitActionResult(succeeded: false, title: "Commit message required", detail: "Enter a concise description of the staged changes.")
        }
        let currentStaged = await stagedFiles(in: repository.path)
        guard currentStaged == preview.files else {
            return GitActionResult(succeeded: false, title: "Staged files changed", detail: "The staging area changed after preview. Review the commit again.")
        }
        let result = await git(["commit", "-m", message], in: repository.path, timeout: 90)
        return actionResult(result, successTitle: "Commit created", successDetail: "The commit was created locally on \(preview.currentBranch). Nothing was pushed.")
    }

    private func executePush(preview: GitActionPreview, repository: RepositoryRecord) async -> GitActionResult {
        if isProtectedBranch(preview.currentBranch), preview.remoteSHA == nil {
            let remoteState = await git(["ls-remote", "--heads", "--tags", "origin"], in: repository.path, timeout: 60)
            guard remoteState.succeeded, remoteState.stdout.trimmed.isEmpty else {
                return GitActionResult(
                    succeeded: false,
                    title: "GitHub repository changed",
                    detail: "The repository is no longer empty. RepoWatch refused the initial protected-branch push; scan and review again."
                )
            }
        }
        let remoteNow = await remoteBranchSHA(preview.currentBranch, in: repository.path)
        guard remoteNow == preview.remoteSHA else {
            return GitActionResult(succeeded: false, title: "Remote branch changed", detail: "GitHub changed after the preview. RepoWatch refused to push; scan and review again.")
        }
        let upstream = await git(["rev-parse", "--abbrev-ref", "@{upstream}"], in: repository.path)
        let arguments = upstream.succeeded
            ? ["push", "origin", preview.currentBranch]
            : ["push", "--set-upstream", "origin", preview.currentBranch]
        let result = await git(arguments, in: repository.path, timeout: 120)
        return actionResult(result, successTitle: "Branch pushed", successDetail: "\(preview.currentBranch) was published without force-pushing.")
    }

    private func executeBranch(preview: GitActionPreview, input: GitActionInput, repository: RepositoryRecord) async -> GitActionResult {
        switch input.branchOperation {
        case .create:
            let name = input.newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
            let validation = await git(["check-ref-format", "--branch", name], in: repository.path)
            guard validation.succeeded else {
                return GitActionResult(succeeded: false, title: "Invalid branch name", detail: errorText(validation))
            }
            let result = await git(["switch", "-c", name], in: repository.path)
            return actionResult(result, successTitle: "Branch created", successDetail: "Created and switched to \(name).")
        case .switchExisting:
            guard (await changedFiles(in: repository.path)).isEmpty else {
                return GitActionResult(succeeded: false, title: "Working tree is not clean", detail: "RepoWatch will not switch to an existing branch while local changes are present. Creating a new branch is still safe and available.")
            }
            guard preview.availableBranches.contains(input.targetBranch) else {
                return GitActionResult(succeeded: false, title: "Choose a branch", detail: "Select an existing local branch.")
            }
            let result = await git(["switch", input.targetBranch], in: repository.path)
            return actionResult(result, successTitle: "Branch switched", successDetail: "The working tree is now on \(input.targetBranch).")
        }
    }

    private func executeMerge(preview: GitActionPreview, input: GitActionInput, repository: RepositoryRecord) async -> GitActionResult {
        let target = input.targetBranch
        guard !target.isEmpty, let expectedTarget = preview.targetSHA else {
            return GitActionResult(succeeded: false, title: "Preview required", detail: "Choose a branch and generate its preview first.")
        }
        let targetNow = (await git(["rev-parse", target], in: repository.path)).stdout.trimmed
        guard targetNow == expectedTarget else {
            return GitActionResult(succeeded: false, title: "Source branch changed", detail: "The source branch moved after preview. RepoWatch refused the merge.")
        }
        guard (await changedFiles(in: repository.path)).isEmpty else {
            return GitActionResult(succeeded: false, title: "Working tree changed", detail: "The working tree is no longer clean. RepoWatch refused the merge.")
        }

        let safetyName = "repowatch/safety/\(preview.currentBranch.replacingOccurrences(of: "/", with: "-"))-\(Int(Date().timeIntervalSince1970))"
        let safety = await git(["branch", safetyName, "HEAD"], in: repository.path)
        guard safety.succeeded else {
            return GitActionResult(succeeded: false, title: "Safety branch failed", detail: errorText(safety))
        }

        let message = input.message.trimmingCharacters(in: .whitespacesAndNewlines)
        if preview.action == .squash {
            let squash = await git(["merge", "--squash", target], in: repository.path, timeout: 120)
            guard squash.succeeded else {
                _ = await git(["reset", "--merge", preview.headSHA], in: repository.path)
                return GitActionResult(succeeded: false, title: "Squash merge stopped", detail: errorText(squash))
            }
            let commitMessage = message.isEmpty ? "Squash merge \(target) into \(preview.currentBranch)" : message
            let commit = await git(["commit", "-m", commitMessage], in: repository.path, timeout: 90)
            if !commit.succeeded {
                _ = await git(["reset", "--merge", preview.headSHA], in: repository.path)
                return GitActionResult(succeeded: false, title: "Squash commit failed and was rolled back", detail: errorText(commit))
            }
            return actionResult(commit, successTitle: "Squash merge committed", successDetail: "Changes were combined into one local commit. Safety branch: \(safetyName). Nothing was pushed.")
        }

        let mergeMessage = message.isEmpty ? "Merge \(target) into \(preview.currentBranch)" : message
        let merge = await git(["merge", "--no-ff", "--no-edit", "-m", mergeMessage, target], in: repository.path, timeout: 120)
        if !merge.succeeded {
            _ = await git(["merge", "--abort"], in: repository.path)
            return GitActionResult(succeeded: false, title: "Merge stopped and aborted", detail: errorText(merge))
        }
        return GitActionResult(succeeded: true, title: "Merge completed", detail: "A local merge commit was created. Safety branch: \(safetyName). Nothing was pushed.")
    }

    private func executePullRequest(preview: GitActionPreview, input: GitActionInput, repository: RepositoryRecord) async -> GitActionResult {
        let title = input.pullRequestTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = input.pullRequestBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = input.baseBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !base.isEmpty else {
            return GitActionResult(succeeded: false, title: "PR details required", detail: "Enter a title and base branch.")
        }
        let result = await runner.run(
            "gh",
            arguments: ["pr", "create", "--draft", "--title", title, "--body", body, "--base", base, "--head", preview.currentBranch],
            in: repository.path,
            timeout: 90
        )
        let url = result.stdout.trimmed
        return actionResult(result, successTitle: "Draft pull request created", successDetail: url.isEmpty ? "The PR is open on GitHub and remains unmerged." : url)
    }

    private func changedFiles(in root: String) async -> [String] {
        Array(Set(await unstagedAndUntrackedFiles(in: root) + stagedFiles(in: root))).sorted()
    }

    private func unstagedAndUntrackedFiles(in root: String) async -> [String] {
        async let trackedResult = git(["diff", "--name-only", "-z"], in: root)
        async let untrackedResult = git(["ls-files", "-z", "--others", "--exclude-standard"], in: root)
        let tracked = await nullSeparated(trackedResult.stdout)
        let untracked = await nullSeparated(untrackedResult.stdout)
        return Array(Set(tracked + untracked)).sorted()
    }

    private func stagedFiles(in root: String) async -> [String] {
        nullSeparated((await git(["diff", "--cached", "--name-only", "-z"], in: root)).stdout).sorted()
    }

    private func availableBranches(in root: String, excluding current: String) async -> [String] {
        let result = await git(
            ["for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/remotes/origin"],
            in: root
        )
        return lines(result.stdout)
            .filter { $0 != current && $0 != "origin/HEAD" && !$0.hasSuffix("/HEAD") }
            .sorted()
    }

    private func remoteBranchSHA(_ branch: String, in root: String) async -> String? {
        let result = await git(["ls-remote", "--heads", "origin", "refs/heads/\(branch)"], in: root, timeout: 45)
        guard result.succeeded else { return nil }
        return result.stdout.split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" }).first.map(String.init)
    }

    private func isProtectedBranch(_ branch: String) -> Bool {
        branch == "main" || branch == "master" || branch.hasPrefix("release/")
    }

    private func repositoryRevision(in root: String, branch: String) async -> String {
        let head = await git(["rev-parse", "HEAD"], in: root)
        if head.succeeded, !head.stdout.trimmed.isEmpty {
            return head.stdout.trimmed
        }
        return "unborn:\(branch)"
    }

    private func blocked(
        _ action: GitActionKind,
        repository: RepositoryRecord,
        head: String = "",
        branch: String = "",
        title: String,
        reason: String,
        branches: [String] = []
    ) -> GitActionPreview {
        GitActionPreview(
            action: action,
            repositoryID: repository.id,
            headSHA: head,
            targetSHA: nil,
            remoteSHA: nil,
            currentBranch: branch,
            title: title,
            summary: reason,
            consequence: "RepoWatch will make no changes.",
            files: [],
            commits: [],
            diffStat: "",
            availableBranches: branches,
            suggestedBaseBranch: nil,
            canExecute: false,
            blocker: reason
        )
    }

    private func actionResult(_ result: CommandResult, successTitle: String, successDetail: String) -> GitActionResult {
        result.succeeded
            ? GitActionResult(succeeded: true, title: successTitle, detail: successDetail)
            : GitActionResult(succeeded: false, title: "Git action failed", detail: errorText(result))
    }

    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private func nullSeparated(_ text: String) -> [String] {
        text.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
    }

    private func changeWarnings(for files: [String], in root: String) async -> [String] {
        let sensitiveNames = [".env", "credential", "credentials", "secret", "private", ".pem", ".p12", "id_rsa", "id_ed25519"]
        var warnings: [String] = []
        for file in files.prefix(500) {
            let lower = file.lowercased()
            if sensitiveNames.contains(where: { lower.contains($0) }) && !lower.hasSuffix(".example") {
                warnings.append("Possible secret-bearing file: \(file). Verify that it is safe to commit.")
            }
            let url = URL(fileURLWithPath: root).appendingPathComponent(file)
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize, size > 10 * 1024 * 1024 {
                warnings.append("Large file: \(file) is \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)). Consider Git LFS.")
            }
        }
        return Array(Set(warnings)).sorted()
    }

    private func errorText(_ result: CommandResult) -> String {
        if result.cancelled { return "The command was cancelled." }
        if result.timedOut { return "The command timed out." }
        let value = (result.stderr.isEmpty ? result.stdout : result.stderr).trimmed
        return value.isEmpty ? "The command exited with status \(result.exitCode)." : value
    }

    private func git(_ arguments: [String], in root: String, timeout: TimeInterval = 30) async -> CommandResult {
        await runner.run("git", arguments: arguments, in: root, timeout: timeout)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
