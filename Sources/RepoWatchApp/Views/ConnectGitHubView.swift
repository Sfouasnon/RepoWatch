import AppKit
import SwiftUI

struct ConnectGitHubView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    let repository: RepositoryRecord

    @State private var selectedRemoteID: String?
    @State private var preview: LocalGitHubConnectionPreview?
    @State private var result: LocalGitHubConnectionResult?
    @State private var isPreparing = false
    @State private var isConnecting = false
    private let service = LocalGitHubConnectionService()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let result {
                resultView(result)
            } else {
                content
            }
            Divider()
            footer
        }
        .frame(width: 820, height: 590)
        .task {
            if model.gitHubRepositories.isEmpty { model.scanGitHub() }
        }
        .onChange(of: selectedRemoteID) { _, newValue in
            guard let newValue, let remote = eligibleRepositories.first(where: { $0.id == newValue }) else {
                preview = nil
                return
            }
            prepare(remote)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "link.badge.plus").font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Connect local folder to GitHub").font(.headline)
                Text(repository.path).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(18)
    }

    private var content: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Empty GitHub repositories").font(.headline)
                Text("Create the repository on GitHub without a README, license, or .gitignore, then refresh this list.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if model.isScanningGitHub && model.gitHubRepositories.isEmpty {
                    ProgressView("Scanning GitHub…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if eligibleRepositories.isEmpty {
                    ContentUnavailableView {
                        Label("No empty repositories", systemImage: "shippingbox")
                    } description: {
                        Text("Create an empty GitHub repository or refresh after creating one.")
                    } actions: {
                        Button("Create on GitHub") {
                            NSWorkspace.shared.open(URL(string: "https://github.com/new")!)
                        }
                        Button("Refresh") { model.scanGitHub() }
                    }
                } else {
                    List(eligibleRepositories, selection: $selectedRemoteID) { remote in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(remote.name).fontWeight(.semibold)
                                Text(remote.isPrivate ? "Private" : "Public")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(remote.nameWithOwner)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .tag(remote.id)
                    }
                    .listStyle(.inset)
                }
            }
            .padding(18)
            .frame(width: 350)

            Divider()

            Group {
                if isPreparing {
                    ProgressView("Preparing connection preview…")
                } else if let preview {
                    previewView(preview)
                } else {
                    ContentUnavailableView("Choose a repository", systemImage: "link", description: Text("RepoWatch will show exactly what it plans to change."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
        }
    }

    private func previewView(_ preview: LocalGitHubConnectionPreview) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(preview.title).font(.title2.weight(.bold))
            Label(preview.remote.nameWithOwner, systemImage: "cloud")
                .font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                PreviewRow(label: "Local folder", value: preview.localPath)
                PreviewRow(label: "Initial branch", value: preview.branchName)
                PreviewRow(label: "Top-level items", value: "\(preview.localEntryCount)")
                PreviewRow(label: "Remote state", value: "Empty")
            }
            .padding(14)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))

            Label(preview.consequence, systemImage: "exclamationmark.shield")
                .font(.callout)
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))

            if let blocker = preview.blocker {
                Label(blocker, systemImage: "hand.raised.fill")
                    .foregroundStyle(StoplightStatus.red.color)
                    .font(.callout)
            }
            Spacer()
        }
    }

    private func resultView(_ result: LocalGitHubConnectionResult) -> some View {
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
            Text("RepoWatch never stages or uploads files during connection.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if result != nil {
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Initialize and Connect") { connect() }
                    .buttonStyle(.borderedProminent)
                    .disabled(preview?.canConnect != true || isConnecting)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
    }

    private var eligibleRepositories: [GitHubRepository] {
        model.gitHubRepositories.filter {
            $0.isEmpty && !$0.isArchived && model.monitoredRepository(matching: $0) == nil
        }
    }

    private func prepare(_ remote: GitHubRepository) {
        isPreparing = true
        Task {
            preview = await service.prepare(local: repository, remote: remote)
            isPreparing = false
        }
    }

    private func connect() {
        guard let preview else { return }
        isConnecting = true
        Task {
            let connection = await service.connect(preview)
            result = connection
            isConnecting = false
            if connection.succeeded {
                model.scan(repository)
                model.scanGitHub()
            }
        }
    }
}

private struct PreviewRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.monospaced()).textSelection(.enabled)
        }
    }
}
