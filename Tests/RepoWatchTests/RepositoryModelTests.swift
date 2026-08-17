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
}
