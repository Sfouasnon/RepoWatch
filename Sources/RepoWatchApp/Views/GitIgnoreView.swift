import AppKit
import SwiftUI

struct GitIgnoreView: View {
    @Environment(\.dismiss) private var dismiss
    let repository: RepositoryRecord
    let initialRules: [String]
    let onCompletion: () -> Void

    @State private var preview: GitIgnorePreview?
    @State private var proposedContents = ""
    @State private var result: GitIgnoreResult?
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var filePickerError: String?
    private let service = GitIgnoreService()

    init(
        repository: RepositoryRecord,
        initialRules: [String] = [],
        onCompletion: @escaping () -> Void
    ) {
        self.repository = repository
        self.initialRules = initialRules
        self.onCompletion = onCompletion
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                if isLoading {
                    ProgressView("Inspecting .gitignore…")
                } else if let result {
                    resultView(result)
                } else if let preview {
                    editor(preview)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: 860, height: 650)
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "eye.slash").font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Git Ignore").font(.headline)
                Text(repository.name).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(18)
    }

    private func editor(_ preview: GitIgnorePreview) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Suggested rules").font(.headline)
                Text("Suggestions are based on this project's files. Add only rules you understand.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Choose Files or Folders…", systemImage: "folder.badge.plus") {
                    filePickerError = nil
                    showFilePicker(preview)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!preview.canEdit)

                if let filePickerError {
                    Label(filePickerError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(StoplightStatus.red.color)
                }

                if let blocker = preview.blocker {
                    Label(blocker, systemImage: "hand.raised.fill")
                        .foregroundStyle(StoplightStatus.red.color)
                        .padding(12)
                } else if preview.suggestions.isEmpty {
                    ContentUnavailableView("No new suggestions", systemImage: "checkmark.circle", description: Text("You can still edit the proposed file directly."))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(preview.suggestions) { suggestion in
                                suggestionRow(suggestion)
                            }
                        }
                    }
                }
            }
            .padding(18)
            .frame(width: 360)
            .frame(maxHeight: .infinity, alignment: .top)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Proposed .gitignore").font(.headline)
                    Spacer()
                    Text(changeSummary)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                TextEditor(text: $proposedContents)
                    .font(.body.monospaced())
                    .padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.quaternary))

                changePreview

                Label("Ignored rules do not remove or untrack files already committed to Git.", systemImage: "info.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func suggestionRow(_ suggestion: GitIgnoreSuggestion) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(suggestion.pattern).font(.callout.monospaced().weight(.semibold))
                Text(suggestion.title).font(.caption.weight(.medium))
                Text(suggestion.reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button(hasRule(suggestion.pattern) ? "Added" : "Add") {
                addRule(suggestion.pattern)
            }
            .disabled(hasRule(suggestion.pattern))
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 11))
    }

    private func resultView(_ result: GitIgnoreResult) -> some View {
        ContentUnavailableView {
            Label(result.title, systemImage: result.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(result.succeeded ? StoplightStatus.green.color : StoplightStatus.red.color)
        } description: {
            Text(result.detail).textSelection(.enabled)
        }
    }

    private var footer: some View {
        HStack {
            Text("Only .gitignore will change. The file will not be staged automatically.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if result != nil {
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Save .gitignore") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(preview?.canEdit != true || preview?.originalContents == proposedContents || isSaving)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    private var originalRules: Set<String> {
        rules(in: preview?.originalContents ?? "")
    }

    private var proposedRules: Set<String> {
        rules(in: proposedContents)
    }

    private var changeSummary: String {
        let added = addedRules.count
        let removed = removedRules.count
        return "+\(added)  −\(removed)"
    }

    private var addedRules: [String] {
        proposedRules.subtracting(originalRules).sorted()
    }

    private var removedRules: [String] {
        originalRules.subtracting(proposedRules).sorted()
    }

    @ViewBuilder
    private var changePreview: some View {
        if addedRules.isEmpty && removedRules.isEmpty {
            Text("No rule changes")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(addedRules.prefix(4), id: \.self) { rule in
                    Text("+ \(rule)").foregroundStyle(StoplightStatus.green.color)
                }
                if addedRules.count > 4 {
                    Text("+ \(addedRules.count - 4) more…").foregroundStyle(StoplightStatus.green.color)
                }
                ForEach(removedRules.prefix(4), id: \.self) { rule in
                    Text("− \(rule)").foregroundStyle(StoplightStatus.red.color)
                }
                if removedRules.count > 4 {
                    Text("− \(removedRules.count - 4) more…").foregroundStyle(StoplightStatus.red.color)
                }
            }
            .font(.caption.monospaced())
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rules(in contents: String) -> Set<String> {
        Set(contents.split(separator: "\n").map(String.init).filter { !$0.trimmed.isEmpty })
    }

    private func hasRule(_ pattern: String) -> Bool {
        proposedContents.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.contains(pattern)
    }

    private func addRule(_ pattern: String) {
        if !proposedContents.isEmpty, !proposedContents.hasSuffix("\n") {
            proposedContents += "\n"
        }
        proposedContents += pattern + "\n"
    }

    private func showFilePicker(_ preview: GitIgnorePreview) {
        let panel = NSOpenPanel()
        panel.title = "Choose files or folders to ignore"
        panel.prompt = "Add to .gitignore"
        panel.message = "Select one or more items inside \(repository.name). RepoWatch will add exact project-relative rules."
        panel.directoryURL = URL(fileURLWithPath: preview.repositoryRoot, isDirectory: true)
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.begin { response in
            guard response == .OK else { return }
            addSelectedURLs(panel.urls, preview: preview)
        }
    }

    private func addSelectedURLs(_ urls: [URL], preview: GitIgnorePreview) {
        var errors: [String] = []
        for url in urls {
            do {
                let rule = try service.exactRule(for: url, within: preview.repositoryRoot)
                addRule(rule)
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        filePickerError = errors.isEmpty ? nil : errors.joined(separator: "\n")
    }

    private func load() async {
        let loaded = await service.prepare(for: repository)
        preview = loaded
        proposedContents = loaded.originalContents
        for rule in initialRules where !hasRule(rule) {
            addRule(rule)
        }
        isLoading = false
    }

    private func save() {
        guard let preview else { return }
        isSaving = true
        Task {
            let saved = await service.save(proposedContents, from: preview)
            result = saved
            isSaving = false
            if saved.succeeded { onCompletion() }
        }
    }
}
