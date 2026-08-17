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
