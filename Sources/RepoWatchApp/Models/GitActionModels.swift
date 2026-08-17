import Foundation

enum GitActionKind: String, CaseIterable, Identifiable {
    case status
    case stage
    case commit
    case push
    case branch
    case merge
    case squash
    case pullRequest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status: "Git Status"
        case .stage: "Add Files"
        case .commit: "Commit"
        case .push: "Push"
        case .branch: "Branch"
        case .merge: "Merge"
        case .squash: "Squash Merge"
        case .pullRequest: "Open Pull Request"
        }
    }

    var symbol: String {
        switch self {
        case .status: "list.bullet.rectangle"
        case .stage: "plus.rectangle.on.folder"
        case .commit: "checkmark.seal"
        case .push: "arrow.up.circle"
        case .branch: "arrow.triangle.branch"
        case .merge: "arrow.triangle.merge"
        case .squash: "arrow.down.to.line.compact"
        case .pullRequest: "arrow.triangle.pull"
        }
    }

    var confirmationLabel: String {
        switch self {
        case .status: "Close"
        case .stage: "Add Selected Files"
        case .commit: "Create Commit"
        case .push: "Push Branch"
        case .branch: "Apply Branch Change"
        case .merge: "Merge Branch"
        case .squash: "Squash and Commit"
        case .pullRequest: "Create Draft PR"
        }
    }

    var isConsequential: Bool { self != .status }
}

enum BranchOperation: String, CaseIterable, Identifiable {
    case create = "Create new"
    case switchExisting = "Switch"
    var id: String { rawValue }
}

struct GitActionPreview {
    let action: GitActionKind
    let repositoryID: UUID
    let headSHA: String
    let targetSHA: String?
    let remoteSHA: String?
    let currentBranch: String
    let title: String
    let summary: String
    let consequence: String
    let files: [String]
    let commits: [String]
    let diffStat: String
    let availableBranches: [String]
    let suggestedBaseBranch: String?
    let canExecute: Bool
    let blocker: String?
}

struct GitActionInput {
    var selectedFiles: Set<String> = []
    var message = ""
    var targetBranch = ""
    var branchOperation: BranchOperation = .create
    var newBranchName = ""
    var baseBranch = ""
    var pullRequestTitle = ""
    var pullRequestBody = ""
}

struct GitActionResult {
    let succeeded: Bool
    let title: String
    let detail: String
}
