import Foundation

enum GitHubInventoryError: LocalizedError {
    case cliUnavailable
    case authenticationRequired(String)
    case accountUnavailable(String)
    case inventoryFailed(String)
    case invalidResponse(String)
    case destinationExists(String)
    case cloneFailed(String)

    var errorDescription: String? {
        switch self {
        case .cliUnavailable:
            "GitHub CLI is not installed."
        case .authenticationRequired(let detail):
            "GitHub authentication is required. \(detail)"
        case .accountUnavailable(let detail):
            "The GitHub account could not be identified. \(detail)"
        case .inventoryFailed(let detail):
            "GitHub repositories could not be scanned. \(detail)"
        case .invalidResponse(let detail):
            "GitHub returned an unreadable repository list. \(detail)"
        case .destinationExists(let path):
            "The clone destination already exists: \(path)"
        case .cloneFailed(let detail):
            "The repository could not be cloned. \(detail)"
        }
    }
}

struct GitHubInventoryService: Sendable {
    private let runner = CommandRunner()

    func scan() async throws -> GitHubInventory {
        guard await runner.isAvailable("gh") else {
            throw GitHubInventoryError.cliUnavailable
        }

        let auth = await runner.run("gh", arguments: ["auth", "status"], timeout: 20)
        guard auth.succeeded else {
            throw GitHubInventoryError.authenticationRequired(errorText(auth))
        }

        let account = await runner.run(
            "gh",
            arguments: ["api", "user", "--jq", ".login"],
            timeout: 20
        )
        guard account.succeeded, !account.stdout.trimmed.isEmpty else {
            throw GitHubInventoryError.accountUnavailable(errorText(account))
        }
        let owner = account.stdout.trimmed

        var response = await runner.run(
            "gh",
            arguments: [
                "api", "--paginate", "--slurp",
                "user/repos?per_page=100&affiliation=owner,collaborator,organization_member&sort=updated",
                "--jq",
                "[.[][] | {name: .name, nameWithOwner: .full_name, url: .html_url, sshUrl: .ssh_url, isPrivate: .private, isArchived: .archived, isFork: .fork, isEmpty: (.size == 0), defaultBranchRef: (if .default_branch then {name: .default_branch} else null end), pushedAt: .pushed_at, updatedAt: .updated_at, description: .description, primaryLanguage: (if .language then {name: .language} else null end)}]"
            ],
            timeout: 120
        )
        if !response.succeeded {
            let fields = "name,nameWithOwner,url,sshUrl,isPrivate,isArchived,isFork,isEmpty,defaultBranchRef,pushedAt,updatedAt,description,primaryLanguage"
            response = await runner.run(
                "gh",
                arguments: ["repo", "list", owner, "--limit", "1000", "--json", fields],
                timeout: 120
            )
        }
        guard response.succeeded else {
            throw GitHubInventoryError.inventoryFailed(errorText(response))
        }

        guard let data = response.stdout.data(using: .utf8) else {
            throw GitHubInventoryError.invalidResponse("The response was not UTF-8.")
        }
        do {
            let repositories = try JSONDecoder().decode([GitHubRepository].self, from: data)
                .sorted(by: sortRepositories)
            return GitHubInventory(owner: owner, repositories: repositories, scannedAt: Date())
        } catch {
            throw GitHubInventoryError.invalidResponse(error.localizedDescription)
        }
    }

    func clone(_ repository: GitHubRepository, into parentDirectory: URL) async throws -> GitHubCloneResult {
        let destination = parentDirectory.appendingPathComponent(repository.name, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw GitHubInventoryError.destinationExists(destination.path)
        }

        let result = await runner.run(
            "gh",
            arguments: ["repo", "clone", repository.nameWithOwner, destination.path],
            in: parentDirectory.path,
            timeout: 300
        )
        guard result.succeeded else {
            if FileManager.default.fileExists(atPath: destination.path) {
                try? FileManager.default.removeItem(at: destination)
            }
            throw GitHubInventoryError.cloneFailed(errorText(result))
        }
        return GitHubCloneResult(repository: repository, localURL: destination)
    }

    static func normalizedRemote(_ rawValue: String) -> String {
        var value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("git@github.com:") {
            value = "https://github.com/" + value.dropFirst("git@github.com:".count)
        } else if value.hasPrefix("ssh://git@github.com/") {
            value = "https://github.com/" + value.dropFirst("ssh://git@github.com/".count)
        }
        while value.hasSuffix("/") { value.removeLast() }
        if value.hasSuffix(".git") { value.removeLast(4) }
        return value
    }

    private func sortRepositories(_ lhs: GitHubRepository, _ rhs: GitHubRepository) -> Bool {
        if lhs.isArchived != rhs.isArchived { return !lhs.isArchived }
        let left = lhs.updatedDate ?? .distantPast
        let right = rhs.updatedDate ?? .distantPast
        if left != right { return left > right }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    private func errorText(_ result: CommandResult) -> String {
        if result.timedOut { return "The command timed out." }
        let value = (result.stderr.isEmpty ? result.stdout : result.stderr).trimmed
        return value.isEmpty ? "The command exited with status \(result.exitCode)." : value
    }
}
