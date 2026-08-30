import Foundation
import Testing
@testable import RepoWatchApp

struct RepositoryModelTests {
    @Test func worstStatusPrefersRed() {
        #expect(StoplightStatus.worst([.green, .yellow, .red]) == .red)
    }

    @Test func worstStatusDoesNotTreatUnknownAsHealthy() {
        #expect(StoplightStatus.worst([.unknown]) == .unknown)
        #expect(StoplightStatus.worst([.unknown, .green]) == .green)
    }

    @Test func unknownSnapshotIsNotGreen() {
        let snapshot = RepositorySnapshot.unknown(for: UUID())
        #expect(snapshot.status == .unknown)
        #expect(snapshot.summary == "Waiting for first scan")
    }

    @Test func olderSnapshotsDecodeWithoutRecommendations() throws {
        let original = RepositorySnapshot.unknown(for: UUID())
        let encoded = try JSONEncoder().encode(original)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "recommendations")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(RepositorySnapshot.self, from: legacyData)
        #expect(decoded.suggestedActions.isEmpty)
    }

    @Test func githubRemoteNormalizationMatchesHTTPSAndSSH() {
        let https = GitHubInventoryService.normalizedRemote("https://github.com/Sfouasnon/What-to-watch.git")
        let ssh = GitHubInventoryService.normalizedRemote("git@github.com:Sfouasnon/What-to-watch.git")
        #expect(https == "https://github.com/sfouasnon/what-to-watch")
        #expect(ssh == https)
    }

    @Test func githubRepositoryDecodesInventoryMetadata() throws {
        let json = """
        {
          "defaultBranchRef": {"name": "main"},
          "description": "Example",
          "isArchived": false,
          "isEmpty": false,
          "isFork": false,
          "isPrivate": false,
          "name": "What-to-watch",
          "nameWithOwner": "Sfouasnon/What-to-watch",
          "primaryLanguage": {"name": "TypeScript"},
          "pushedAt": "2026-08-16T02:58:16Z",
          "sshUrl": "git@github.com:Sfouasnon/What-to-watch.git",
          "updatedAt": "2026-08-16T02:58:20Z",
          "url": "https://github.com/Sfouasnon/What-to-watch"
        }
        """
        let repository = try JSONDecoder().decode(GitHubRepository.self, from: Data(json.utf8))
        #expect(repository.defaultBranchName == "main")
        #expect(repository.primaryLanguage?.name == "TypeScript")
        #expect(repository.updatedDate != nil)
    }

    @Test func vercelProductionOnDifferentBranchIsHealthy() {
        let result = IntegrationStatusClassifier.vercelDeployment(
            state: "READY",
            expectedSHA: "bb92656b964321654149a121de110a6324f43911",
            expectedBranch: "FirstUpdate",
            deployedSHA: "70443f9721aa3e15b1a22e94c0ce8ab255506600",
            deployedBranch: "main"
        )

        #expect(result.status == .green)
        #expect(result.title == "Production is ready on main")
        #expect(result.detail.contains("FirstUpdate is not the production branch"))
    }

    @Test func vercelMismatchOnSameBranchStillNeedsReview() {
        let result = IntegrationStatusClassifier.vercelDeployment(
            state: "READY",
            expectedSHA: "bbbbbbbb964321654149a121de110a6324f43911",
            expectedBranch: "origin/main",
            deployedSHA: "aaaaaaaa21aa3e15b1a22e94c0ce8ab255506600",
            deployedBranch: "refs/heads/main"
        )

        #expect(result.status == .yellow)
        #expect(result.title == "Production is behind GitHub")
        #expect(result.detail.contains("on main"))
    }

    @Test func vercelFailedDeploymentRemainsAnErrorAcrossBranches() {
        let result = IntegrationStatusClassifier.vercelDeployment(
            state: "ERROR",
            expectedSHA: "bbbbbbbb964321654149a121de110a6324f43911",
            expectedBranch: "feature/new-work",
            deployedSHA: "aaaaaaaa21aa3e15b1a22e94c0ce8ab255506600",
            deployedBranch: "main"
        )

        #expect(result.status == .red)
        #expect(result.title == "Production deployment failed")
    }

    @Test func unavailableSupabaseChecksAreInformational() {
        #expect(IntegrationStatusClassifier.supabaseNotLinked.status == .unknown)
        #expect(IntegrationStatusClassifier.supabaseCLIUnavailable.status == .unknown)
        #expect(StoplightStatus.worst([.green, IntegrationStatusClassifier.supabaseNotLinked.status]) == .green)
    }

    @Test func deterministicRecommendationsRecognizeGeneratedViteFilesAndLockfiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RepoWatchRecommendationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("node_modules/\n".utf8).write(to: root.appendingPathComponent(".gitignore"))

        let status = """
         M package-lock.json
        ?? vite.config.js.timestamp-111-one.mjs
        ?? vite.config.js.timestamp-222-two.mjs
        """
        let recommendations = DeterministicRecommendationEngine.analyzeGitRepository(
            root: root.path,
            porcelainStatus: status
        )

        let ignore = recommendations.first { $0.kind == .ignorePattern }
        #expect(ignore?.pattern == "vite.config.js.timestamp-*.mjs")
        #expect(ignore?.title == "Ignore 2 generated Vite files")

        let lockfile = recommendations.first { $0.kind == .reviewLockfile }
        #expect(lockfile?.targetPath == "package-lock.json")
        #expect(lockfile?.detail.contains("without its dependency manifest") == true)
    }

    @Test func commandRunnerBoundsVerboseTimedOutCommandsAndSupportsCancellation() async {
        let runner = CommandRunner()
        let verbose = await runner.run("yes", timeout: 0.2)
        #expect(verbose.timedOut)
        #expect(verbose.stdout.utf8.count <= 4 * 1024 * 1024)

        let task = Task { await runner.run("sleep", arguments: ["10"], timeout: 30) }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let cancelled = await task.value
        #expect(cancelled.cancelled)
    }
}
