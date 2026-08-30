import SwiftUI

struct GitActionDialog: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller: GitActionController
    let onCompletion: () -> Void

    init(action: GitActionKind, repository: RepositoryRecord, onCompletion: @escaping () -> Void) {
        _controller = StateObject(wrappedValue: GitActionController(action: action, repository: repository))
        self.onCompletion = onCompletion
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                if controller.isLoading {
                    ProgressView("Preparing a fresh preview…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let result = controller.result {
                    resultView(result)
                } else if let preview = controller.preview {
                    previewView(preview)
                }
            }
            Divider()
            footer
        }
        .frame(width: 720, height: 610)
        .task { controller.load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: controller.action.symbol)
                .font(.title2)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(controller.action.title).font(.headline)
                Text(controller.repository.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(18)
    }

    @ViewBuilder
    private func previewView(_ preview: GitActionPreview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(preview.title).font(.title2.weight(.bold))
                    Text(preview.summary).foregroundStyle(.secondary).textSelection(.enabled)
                }

                Label(preview.consequence, systemImage: preview.action.isConsequential ? "exclamationmark.shield" : "eye")
                    .font(.callout)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))

                if let blocker = preview.blocker {
                    Label(blocker, systemImage: "hand.raised.fill")
                        .foregroundStyle(StoplightStatus.red.color)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StoplightStatus.red.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        .textSelection(.enabled)
                }

                if !preview.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Label("Review warnings", systemImage: "exclamationmark.triangle.fill").font(.headline)
                        ForEach(preview.warnings, id: \.self) { warning in
                            Text(warning).font(.callout).textSelection(.enabled)
                        }
                    }
                    .foregroundStyle(StoplightStatus.yellow.color)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StoplightStatus.yellow.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }

                actionInputs(preview)

                if !preview.commits.isEmpty {
                    PreviewSection(title: "Commits", items: preview.commits)
                }
                if !preview.diffStat.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Files that change").font(.headline)
                        Text(preview.diffStat)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func actionInputs(_ preview: GitActionPreview) -> some View {
        switch preview.action {
        case .status:
            PreviewSection(title: "Changed files", items: preview.files, emptyText: "No changed files")

        case .locks:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Verified stale locks").font(.headline)
                    Spacer()
                    Button("Select All") { controller.input.selectedFiles = Set(preview.files) }
                    Button("Clear") { controller.input.selectedFiles.removeAll() }
                }
                ForEach(preview.files, id: \.self) { file in
                    Toggle(file, isOn: Binding(
                        get: { controller.input.selectedFiles.contains(file) },
                        set: { selected in
                            if selected { controller.input.selectedFiles.insert(file) }
                            else { controller.input.selectedFiles.remove(file) }
                        }
                    ))
                    .font(.callout.monospaced())
                }
            }

        case .stage:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Files to add").font(.headline)
                    Spacer()
                    Button("Select All") { controller.input.selectedFiles = Set(preview.files) }
                    Button("Clear") { controller.input.selectedFiles.removeAll() }
                }
                ForEach(preview.files, id: \.self) { file in
                    Toggle(file, isOn: Binding(
                        get: { controller.input.selectedFiles.contains(file) },
                        set: { selected in
                            if selected { controller.input.selectedFiles.insert(file) }
                            else { controller.input.selectedFiles.remove(file) }
                        }
                    ))
                    .font(.callout.monospaced())
                }
            }

        case .commit:
            TextField("Commit message", text: $controller.input.message)
                .textFieldStyle(.roundedBorder)
            PreviewSection(title: "Staged files", items: preview.files)

        case .push, .fastForward:
            EmptyView()

        case .branch:
            Picker("Operation", selection: $controller.input.branchOperation) {
                ForEach(BranchOperation.allCases) { operation in
                    Text(operation.rawValue).tag(operation)
                }
            }
            .pickerStyle(.segmented)
            if controller.input.branchOperation == .create {
                TextField("New branch name (for example: feature/watch-status)", text: $controller.input.newBranchName)
                    .textFieldStyle(.roundedBorder)
            } else {
                Picker("Existing branch", selection: $controller.input.targetBranch) {
                    ForEach(preview.availableBranches, id: \.self) { Text($0).tag($0) }
                }
            }

        case .merge, .squash:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("Source branch", selection: $controller.input.targetBranch) {
                        ForEach(preview.availableBranches, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Preview Changes") { controller.refreshMergePreview() }
                        .buttonStyle(.borderedProminent)
                }
                TextField("Commit message (optional)", text: $controller.input.message)
                    .textFieldStyle(.roundedBorder)
            }

        case .pullRequest:
            VStack(alignment: .leading, spacing: 9) {
                TextField("PR title", text: $controller.input.pullRequestTitle)
                    .textFieldStyle(.roundedBorder)
                TextField("Base branch", text: $controller.input.baseBranch)
                    .textFieldStyle(.roundedBorder)
                TextEditor(text: $controller.input.pullRequestBody)
                    .font(.body)
                    .frame(minHeight: 100)
                    .padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(.quaternary))
                    .overlay(alignment: .topLeading) {
                        if controller.input.pullRequestBody.isEmpty {
                            Text("Describe what changed, why, impact, and validation…")
                                .foregroundStyle(.tertiary)
                                .padding(12)
                                .allowsHitTesting(false)
                        }
                    }
                Text("The pull request will be created as a draft.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func resultView(_ result: GitActionResult) -> some View {
        ContentUnavailableView {
            Label(result.title, systemImage: result.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(result.succeeded ? StoplightStatus.green.color : StoplightStatus.red.color)
        } description: {
            Text(result.detail).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if let preview = controller.preview, preview.action.isConsequential, controller.result == nil {
                Text(preview.headSHA.hasPrefix("unborn:")
                    ? "Verified against new branch \(preview.currentBranch)"
                    : "Verified against HEAD \(String(preview.headSHA.prefix(8)))")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if controller.result != nil {
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            } else if controller.action == .status {
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(controller.action.confirmationLabel) {
                    controller.execute(onCompletion: onCompletion)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canExecute)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    private var canExecute: Bool {
        guard let preview = controller.preview, preview.canExecute, !controller.isExecuting else { return false }
        switch preview.action {
        case .stage, .locks: return !controller.input.selectedFiles.isEmpty
        case .commit: return !controller.input.message.trimmed.isEmpty
        case .branch:
            return controller.input.branchOperation == .create
                ? !controller.input.newBranchName.trimmed.isEmpty
                : (!controller.input.targetBranch.isEmpty && preview.files.isEmpty)
        case .merge, .squash: return preview.targetSHA != nil && !controller.input.targetBranch.isEmpty
        case .pullRequest:
            return !controller.input.pullRequestTitle.trimmed.isEmpty && !controller.input.baseBranch.trimmed.isEmpty
        default: return true
        }
    }
}

private struct PreviewSection: View {
    let title: String
    let items: [String]
    var emptyText = "None"

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            if items.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(items, id: \.self) { item in
                        Text(item)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}
