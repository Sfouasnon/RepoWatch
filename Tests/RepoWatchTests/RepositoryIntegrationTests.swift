import Foundation
import Testing
@testable import RepoWatchApp

struct RepositoryIntegrationTests {
    @Test func scannerAndGuardedPublishFlow() async throws {
        let fixture = try GitFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let repository = RepositoryRecord(name: "Fixture", path: fixture.working.path)
        let scanner = RepositoryScanner()

        let clean = await scanner.scan(repository)
        #expect(clean.status == .green)
        #expect(clean.aheadCount == 0)
        #expect(clean.behindCount == 0)

        try Data("local draft\n".utf8).write(to: fixture.working.appendingPathComponent("draft.txt"))
        let dirty = await scanner.scan(repository)
        #expect(dirty.status == .yellow)
        #expect(dirty.untrackedCount == 1)

        let actions = GitActionService()
        let stagePreview = await actions.prepare(.stage, for: repository)
        #expect(stagePreview.files == ["draft.txt"])

        var stageInput = GitActionInput()
        stageInput.selectedFiles = ["draft.txt"]
        let stage = await actions.execute(preview: stagePreview, input: stageInput, repository: repository)
        #expect(stage.succeeded)

        let commitPreview = await actions.prepare(.commit, for: repository)
        #expect(commitPreview.files == ["draft.txt"])
        var commitInput = GitActionInput()
        commitInput.message = "Add draft fixture"
        let commit = await actions.execute(preview: commitPreview, input: commitInput, repository: repository)
        #expect(commit.succeeded)

        let pushPreview = await actions.prepare(.push, for: repository)
        #expect(pushPreview.canExecute)
        let push = await actions.execute(preview: pushPreview, input: GitActionInput(), repository: repository)
        #expect(push.succeeded)

        let synchronized = await scanner.scan(repository)
        #expect(synchronized.status == .green)
    }

    @Test func connectsPlainFolderAndBootstrapsVerifiedEmptyRemote() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RepoWatchConnectTests-\(UUID().uuidString)", isDirectory: true)
        let local = root.appendingPathComponent("local", isDirectory: true)
        let remote = root.appendingPathComponent("remote.git", isDirectory: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try runGit(["init", "--bare", remote.path], in: root)
        try Data("# Connected fixture\n".utf8).write(to: local.appendingPathComponent("README.md"))

        let repository = RepositoryRecord(name: "Connected Fixture", path: local.path)
        let githubRepository = GitHubRepository(
            name: "remote",
            nameWithOwner: "fixture/remote",
            url: remote.path,
            sshUrl: remote.path,
            isPrivate: true,
            isArchived: false,
            isFork: false,
            isEmpty: true,
            defaultBranchRef: nil,
            pushedAt: nil,
            updatedAt: nil,
            description: nil,
            primaryLanguage: nil
        )

        let connector = LocalGitHubConnectionService()
        let connectionPreview = await connector.prepare(local: repository, remote: githubRepository)
        #expect(connectionPreview.canConnect)
        #expect(connectionPreview.initializesGit)
        #expect(connectionPreview.branchName == "main")

        let connection = await connector.connect(connectionPreview)
        #expect(connection.succeeded)
        #expect(try runGit(["remote", "get-url", "origin"], in: local).trimmed == remote.path)

        try runGit(["config", "user.name", "RepoWatch Tests"], in: local)
        try runGit(["config", "user.email", "repowatch-tests@example.invalid"], in: local)

        let actions = GitActionService()
        let stagePreview = await actions.prepare(.stage, for: repository)
        #expect(stagePreview.headSHA == "unborn:main")
        #expect(stagePreview.files == ["README.md"])
        var stageInput = GitActionInput()
        stageInput.selectedFiles = ["README.md"]
        #expect((await actions.execute(preview: stagePreview, input: stageInput, repository: repository)).succeeded)

        let commitPreview = await actions.prepare(.commit, for: repository)
        #expect(commitPreview.canExecute)
        var commitInput = GitActionInput()
        commitInput.message = "Initial commit"
        #expect((await actions.execute(preview: commitPreview, input: commitInput, repository: repository)).succeeded)

        let pushPreview = await actions.prepare(.push, for: repository)
        #expect(pushPreview.canExecute)
        #expect(pushPreview.currentBranch == "main")
        #expect(pushPreview.title == "Publish the initial main branch")
        #expect((await actions.execute(preview: pushPreview, input: GitActionInput(), repository: repository)).succeeded)

        let synchronized = await RepositoryScanner().scan(repository)
        #expect(synchronized.status == .green)
        #expect(synchronized.branch == "main")
    }

    @Test func gitIgnorePreservesExistingRulesAndRefusesStaleOverwrite() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RepoWatchIgnoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try runGit(["init", "-b", "main"], in: root)
        try runGit(["config", "user.name", "RepoWatch Tests"], in: root)
        try runGit(["config", "user.email", "repowatch-tests@example.invalid"], in: root)
        try Data("{\"name\":\"fixture\"}\n".utf8).write(to: root.appendingPathComponent("package.json"))
        try Data("existing/\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
        try Data("SAFE_EXAMPLE=true\n".utf8).write(to: root.appendingPathComponent(".env.example"))
        try runGit(["add", "package.json", ".gitignore", ".env.example"], in: root)
        try runGit(["commit", "-m", "Initial files"], in: root)
        try Data("SECRET=value\n".utf8).write(to: root.appendingPathComponent(".env"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        try Data("generated\n".utf8).write(to: root.appendingPathComponent("node_modules/generated.txt"))
        let selectedDirectory = root.appendingPathComponent("Local Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: selectedDirectory, withIntermediateDirectories: true)
        let selectedFile = selectedDirectory.appendingPathComponent("render[1]?.tmp")
        try Data("temporary\n".utf8).write(to: selectedFile)

        let repository = RepositoryRecord(name: "Ignore Fixture", path: root.path)
        let service = GitIgnoreService()
        let preview = await service.prepare(for: repository)
        #expect(preview.canEdit)
        #expect(preview.originalContents == "existing/\n")
        #expect(preview.suggestions.contains(where: { $0.pattern == ".env" }))
        #expect(preview.suggestions.contains(where: { $0.pattern == "node_modules/" }))
        #expect(try service.exactRule(for: selectedDirectory, within: root.path) == "/Local Cache/")
        #expect(try service.exactRule(for: selectedFile, within: root.path) == "/Local Cache/render\\[1\\]\\?.tmp")

        var rejectedOutsideItem = false
        do {
            _ = try service.exactRule(for: root.deletingLastPathComponent(), within: root.path)
        } catch {
            rejectedOutsideItem = true
        }
        #expect(rejectedOutsideItem)

        let proposed = preview.originalContents + ".env\nnode_modules/\n"
        let saved = await service.save(proposed, from: preview)
        #expect(saved.succeeded)
        #expect(try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8) == proposed)
        #expect(try runGit(["check-ignore", ".env"], in: root).trimmed == ".env")
        #expect(try runGit(["ls-files", ".env.example"], in: root).trimmed == ".env.example")
        #expect(try runGit(["diff", "--cached", "--name-only"], in: root).trimmed.isEmpty)

        let stalePreview = await service.prepare(for: repository)
        try Data((proposed + "external-change/\n").utf8).write(to: root.appendingPathComponent(".gitignore"))
        let staleSave = await service.save(proposed + "coverage/\n", from: stalePreview)
        #expect(!staleSave.succeeded)
        #expect(staleSave.title == ".gitignore changed")
        #expect(try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8).hasSuffix("external-change/\n"))
    }

    @Test func scannerSuggestsNestedRepositoryInsteadOfConnectingParent() async throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("RepoWatchNestedTests-\(UUID().uuidString)", isDirectory: true)
        let nested = parent.appendingPathComponent("ActualProject", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }

        try runGit(["init", "-b", "main"], in: nested)
        try runGit(["remote", "add", "origin", "https://github.com/example/ActualProject.git"], in: nested)

        let repository = RepositoryRecord(name: "Parent", path: parent.path)
        let snapshot = await RepositoryScanner().scan(repository)
        let recommendation = snapshot.suggestedActions.first

        #expect(snapshot.status == .red)
        #expect(recommendation?.kind == .nestedRepository)
        #expect(recommendation?.targetPath?.hasSuffix("/ActualProject") == true)
        #expect(FileManager.default.fileExists(atPath: recommendation?.targetPath ?? ""))
        #expect(recommendation?.detail.contains("example/ActualProject.git") == true)
    }

    @Test func staleGitLockCanBeReviewedAndRecovered() async throws {
        let fixture = try GitFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let lock = fixture.working.appendingPathComponent(".git/index.lock")
        try Data().write(to: lock)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: lock.path)

        let repository = RepositoryRecord(name: "Locked Fixture", path: fixture.working.path)
        let scannerSnapshot = await RepositoryScanner().scan(repository)
        #expect(scannerSnapshot.status == .yellow)
        #expect(scannerSnapshot.findings.contains(where: { $0.title == "Git metadata is locked" }))

        let actions = GitActionService()
        let preview = await actions.prepare(.locks, for: repository)
        #expect(preview.canExecute)
        #expect(preview.files == ["index.lock"])
        var input = GitActionInput()
        input.selectedFiles = ["index.lock"]
        let result = await actions.execute(preview: preview, input: input, repository: repository)
        #expect(result.succeeded)
        #expect(!FileManager.default.fileExists(atPath: lock.path))
    }

    @Test func branchCanOnlyUpdateByFastForward() async throws {
        let fixture = try GitFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let other = fixture.root.appendingPathComponent("other", isDirectory: true)
        try runGit(["clone", fixture.remote.path, other.path], in: fixture.root)
        try runGit(["switch", "feature/fixture"], in: other)
        try runGit(["config", "user.name", "RepoWatch Tests"], in: other)
        try runGit(["config", "user.email", "repowatch-tests@example.invalid"], in: other)
        try Data("upstream\n".utf8).write(to: other.appendingPathComponent("upstream.txt"))
        try runGit(["add", "upstream.txt"], in: other)
        try runGit(["commit", "-m", "Add upstream fixture"], in: other)
        try runGit(["push", "origin", "feature/fixture"], in: other)

        let repository = RepositoryRecord(name: "Behind Fixture", path: fixture.working.path)
        let actions = GitActionService()
        let preview = await actions.prepare(.fastForward, for: repository)
        #expect(preview.canExecute)
        let result = await actions.execute(preview: preview, input: GitActionInput(), repository: repository)
        #expect(result.succeeded)
        #expect(FileManager.default.fileExists(atPath: fixture.working.appendingPathComponent("upstream.txt").path))
    }
}

private struct GitFixture {
    let root: URL
    let working: URL
    let remote: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RepoWatchTests-\(UUID().uuidString)", isDirectory: true)
        working = root.appendingPathComponent("working", isDirectory: true)
        remote = root.appendingPathComponent("remote.git", isDirectory: true)
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        try runGit(["init", "--bare", remote.path], in: root)
        try runGit(["init", "-b", "feature/fixture"], in: working)
        try runGit(["config", "user.name", "RepoWatch Tests"], in: working)
        try runGit(["config", "user.email", "repowatch-tests@example.invalid"], in: working)
        try Data("# Fixture\n".utf8).write(to: working.appendingPathComponent("README.md"))
        try runGit(["add", "README.md"], in: working)
        try runGit(["commit", "-m", "Initial fixture"], in: working)
        try runGit(["remote", "add", "origin", remote.path], in: working)
        try runGit(["push", "--set-upstream", "origin", "feature/fixture"], in: working)
    }
}

@discardableResult
private func runGit(_ arguments: [String], in directory: URL) throws -> String {
    let process = Process()
    let stdout = Pipe()
    let stderr = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.standardOutput = stdout
    process.standardError = stderr
    try process.run()
    process.waitUntilExit()
    let output = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let error = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    guard process.terminationStatus == 0 else {
        throw GitFixtureError.commandFailed(arguments.joined(separator: " "), error)
    }
    return output
}

private enum GitFixtureError: Error {
    case commandFailed(String, String)
}
