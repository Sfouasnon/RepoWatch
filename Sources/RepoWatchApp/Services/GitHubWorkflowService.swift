import Foundation

struct GitHubWorkflowService: Sendable {
    private struct PullRequest: Decodable {
        let url: String
        let state: String
        let isDraft: Bool
        let mergeable: String
        let reviewDecision: String?
        let statusCheckRollup: [Check]?
    }

    private struct Check: Decodable {
        let conclusion: String?
        let status: String?
    }

    private struct RepositoryAccess: Decodable {
        struct Permissions: Decodable {
            let admin: Bool?
            let maintain: Bool?
            let push: Bool?
            let triage: Bool?
            let pull: Bool?
        }
        let permissions: Permissions?
    }

    private let runner = CommandRunner()

    func currentPullRequest(at root: String) async -> Finding? {
        guard await runner.isAvailable("gh") else { return nil }
        let response = await runner.run(
            "gh",
            arguments: ["pr", "view", "--json", "url,state,isDraft,mergeable,reviewDecision,statusCheckRollup"],
            in: root,
            timeout: 30
        )
        guard response.succeeded,
              let data = response.stdout.data(using: .utf8),
              let pullRequest = try? JSONDecoder().decode(PullRequest.self, from: data) else { return nil }
        let checks = pullRequest.statusCheckRollup ?? []
        let failures = checks.filter { ["FAILURE", "ERROR", "CANCELLED", "TIMED_OUT"].contains($0.conclusion ?? "") }.count
        let pending = checks.filter { $0.status != "COMPLETED" }.count
        let status: StoplightStatus = failures > 0 || pullRequest.mergeable == "CONFLICTING" ? .red : (pending > 0 || pullRequest.isDraft || pullRequest.reviewDecision != "APPROVED" ? .yellow : .green)
        let mode = pullRequest.isDraft ? "Draft" : pullRequest.state.capitalized
        return Finding(
            kind: .github,
            status: status,
            title: "\(mode) pull request · \(failures) failed · \(pending) pending",
            detail: "Review: \(pullRequest.reviewDecision ?? "not decided") · Mergeability: \(pullRequest.mergeable) · \(pullRequest.url)"
        )
    }

    func accessAndProtection(remoteURL: String, branch: String?, at root: String) async -> [Finding] {
        guard await runner.isAvailable("gh"), let nameWithOwner = nameWithOwner(from: remoteURL) else { return [] }
        let accessResponse = await runner.run("gh", arguments: ["api", "repos/\(nameWithOwner)"], in: root, timeout: 30)
        var findings: [Finding] = []
        if accessResponse.succeeded,
           let data = accessResponse.stdout.data(using: .utf8),
           let access = try? JSONDecoder().decode(RepositoryAccess.self, from: data),
           let permissions = access.permissions {
            let canPush = permissions.push == true || permissions.maintain == true || permissions.admin == true
            let level = permissions.admin == true ? "admin" : (permissions.maintain == true ? "maintain" : (permissions.push == true ? "write" : (permissions.triage == true ? "triage" : "read")))
            findings.append(Finding(
                kind: .github,
                status: canPush ? .green : .yellow,
                title: canPush ? "GitHub write permission verified" : "GitHub repository is read-only",
                detail: "Authenticated access to \(nameWithOwner): \(level). RepoWatch cannot grant repository permissions; an owner must change them on GitHub."
            ))
        }
        if let branch, !branch.isEmpty {
            let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
            let protection = await runner.run("gh", arguments: ["api", "repos/\(nameWithOwner)/branches/\(encodedBranch)/protection"], in: root, timeout: 30)
            if protection.succeeded {
                findings.append(Finding(kind: .github, status: .green, title: "GitHub branch protection detected", detail: "\(branch) is governed by a GitHub branch protection rule. RepoWatch will continue to use topic branches and pull requests."))
            }
        }
        return findings
    }

    private func nameWithOwner(from remote: String) -> String? {
        let normalized = GitHubInventoryService.normalizedRemote(remote)
        guard let range = normalized.range(of: "github.com/") else { return nil }
        let value = String(normalized[range.upperBound...])
        return value.split(separator: "/").count >= 2 ? value : nil
    }
}
