import Foundation

struct GitHubRepository: Identifiable, Decodable, Hashable, Sendable {
    struct NamedValue: Decodable, Hashable, Sendable {
        let name: String
    }

    var id: String { nameWithOwner }
    let name: String
    let nameWithOwner: String
    let url: String
    let sshUrl: String
    let isPrivate: Bool
    let isArchived: Bool
    let isFork: Bool
    let isEmpty: Bool
    let defaultBranchRef: NamedValue?
    let pushedAt: String?
    let updatedAt: String?
    let description: String?
    let primaryLanguage: NamedValue?

    var defaultBranchName: String? {
        guard let name = defaultBranchRef?.name, !name.isEmpty else { return nil }
        return name
    }

    var pushedDate: Date? { pushedAt.flatMap(Self.parseDate) }
    var updatedDate: Date? { updatedAt.flatMap(Self.parseDate) }

    private static func parseDate(_ value: String) -> Date? {
        ISO8601DateFormatter().date(from: value)
    }
}

struct GitHubInventory: Sendable {
    let owner: String
    let repositories: [GitHubRepository]
    let scannedAt: Date
}

struct GitHubCloneResult: Sendable {
    let repository: GitHubRepository
    let localURL: URL
}

struct GitHubAuthState: Sendable {
    let isCLIAvailable: Bool
    let isAuthenticated: Bool
    let login: String?
    let scopes: [String]
    let detail: String

    static let unknown = GitHubAuthState(
        isCLIAvailable: false,
        isAuthenticated: false,
        login: nil,
        scopes: [],
        detail: "GitHub authentication has not been checked."
    )
}
