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
}
