import Foundation

@MainActor
final class GitActionController: ObservableObject {
    @Published private(set) var preview: GitActionPreview?
    @Published private(set) var result: GitActionResult?
    @Published private(set) var isLoading = false
    @Published private(set) var isExecuting = false
    @Published var input = GitActionInput()

    let action: GitActionKind
    let repository: RepositoryRecord
    private let service = GitActionService()

    init(action: GitActionKind, repository: RepositoryRecord) {
        self.action = action
        self.repository = repository
    }

    func load(targetBranch: String? = nil) {
        isLoading = true
        result = nil
        Task {
            let loaded = await service.prepare(action, for: repository, targetBranch: targetBranch)
            preview = loaded
            if input.targetBranch.isEmpty, let first = loaded.availableBranches.first {
                input.targetBranch = first
            }
            if input.baseBranch.isEmpty, let base = loaded.suggestedBaseBranch {
                input.baseBranch = base
            }
            if input.pullRequestTitle.isEmpty {
                input.pullRequestTitle = loaded.commits.first.map { commit in
                    commit.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? "Update \(loaded.currentBranch)"
                } ?? "Update \(loaded.currentBranch)"
            }
            isLoading = false
        }
    }

    func refreshMergePreview() {
        load(targetBranch: input.targetBranch)
    }

    func execute(onCompletion: @escaping () -> Void) {
        guard let preview, preview.canExecute else { return }
        isExecuting = true
        Task {
            result = await service.execute(preview: preview, input: input, repository: repository)
            isExecuting = false
            if result?.succeeded == true { onCompletion() }
        }
    }
}
