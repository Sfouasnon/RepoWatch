import Foundation

struct GitHubAccountService: Sendable {
    private struct AuthJSON: Decodable {
        let login: String?
        let scopes: [String]?
        let active: Bool?
    }

    private let runner = CommandRunner()

    func status() async -> GitHubAuthState {
        guard await runner.isAvailable("gh") else {
            return GitHubAuthState(isCLIAvailable: false, isAuthenticated: false, login: nil, scopes: [], detail: "Install GitHub CLI to connect an account securely.")
        }
        let auth = await runner.run("gh", arguments: ["auth", "status", "--active", "--hostname", "github.com"], timeout: 20)
        guard auth.succeeded else {
            return GitHubAuthState(isCLIAvailable: true, isAuthenticated: false, login: nil, scopes: [], detail: auth.stderr.trimmed.isEmpty ? "Sign in to GitHub CLI." : auth.stderr.trimmed)
        }
        let account = await runner.run("gh", arguments: ["api", "user", "--jq", ".login"], timeout: 20)
        let json = await runner.run("gh", arguments: ["auth", "status", "--active", "--hostname", "github.com", "--json", "login,scopes,active"], timeout: 20)
        let decoded = json.stdout.data(using: .utf8).flatMap { try? JSONDecoder().decode(AuthJSON.self, from: $0) }
        let login = decoded?.login ?? (account.succeeded ? account.stdout.trimmed : nil)
        let scopes = decoded?.scopes ?? []
        let permissionSummary = scopes.isEmpty ? "Permissions are managed by GitHub CLI." : "Scopes: \(scopes.joined(separator: ", "))."
        return GitHubAuthState(isCLIAvailable: true, isAuthenticated: account.succeeded, login: login, scopes: scopes, detail: permissionSummary)
    }

    func configureGitCredentials() async -> CommandResult {
        await runner.run("gh", arguments: ["auth", "setup-git", "--hostname", "github.com"], timeout: 30)
    }
}
