import AppKit
import SwiftUI

struct ConnectGitHubView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    let repository: RepositoryRecord

    @State private var searchText = ""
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
            model.scanGitHub()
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
            authStatus
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(18)
    }

    @ViewBuilder
    private var authStatus: some View {
        if model.gitHubAuthState.isAuthenticated {
            Label(model.gitHubAuthState.login.map { "@\($0)" } ?? "Authenticated", systemImage: "checkmark.shield.fill")
                .foregroundStyle(StoplightStatus.green.color)
                .help(model.gitHubAuthState.detail)
        } else {
            Button("Sign In Securely…", systemImage: "person.badge.key") {
                model.beginGitHubSignIn()
            }
            .help("Opens GitHub CLI's browser sign-in. RepoWatch never sees or stores your password or token.")
        }
    }

    private var content: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                repositoryListHeader
                if let notice = model.gitHubNotice {
                    noticeBanner(notice)
                }
                if let error = model.gitHubError {
                    errorBanner(error)
                }
                if model.isScanningGitHub && model.gitHubRepositories.isEmpty {
                    ProgressView("Scanning GitHub…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.gitHubError != nil && model.gitHubRepositories.isEmpty {
                    Spacer()
                } else if eligibleRepositories.isEmpty {
                    ContentUnavailableView {
                        Label(searchText.isEmpty ? "No connectable repositories" : "No matches", systemImage: "shippingbox")
                    } description: {
                        Text(searchText.isEmpty
                            ? "Create a repository on GitHub, then refresh. Empty repositories connect directly; repositories with history must be cloned."
                            : "No repository matches “\(normalizedSearchText)”. Refresh rescans GitHub; Clear Search shows every repository.")
                    } actions: {
                        if !searchText.isEmpty {
                            Button("Clear Search") { searchText = "" }
                        }
                        Button("Refresh") { model.scanGitHub() }
                        Button("Create on GitHub") {
                            NSWorkspace.shared.open(URL(string: "https://github.com/new")!)
                        }
                    }
                } else {
                    List(eligibleRepositories, selection: $selectedRemoteID) { remote in
                        repositoryRow(remote)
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
                    ProgressView("Checking the repository on GitHub…")
                } else if let preview {
                    previewView(preview)
                } else {
                    ContentUnavailableView(
                        "Choose a repository",
                        systemImage: "link",
                        description: Text("RepoWatch verifies on GitHub that the repository is still empty, then shows exactly what it plans to change.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
        }
    }

    private var repositoryListHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("GitHub repositories").font(.headline)
                Spacer()
                if model.isScanningGitHub {
                    ProgressView().controlSize(.small)
                }
                Button {
                    model.scanGitHub()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(model.isScanningGitHub)
                .help("Refresh the repository list from GitHub")
            }
            Text(scanSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Search repositories", text: $searchText)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var scanSummary: String {
        if model.isScanningGitHub { return "Scanning GitHub…" }
        guard let scannedAt = model.gitHubScannedAt else {
            return "Empty repositories connect directly; others must be cloned."
        }
        return "Scanned \(scannedAt.formatted(date: .omitted, time: .shortened)). Selecting a repository verifies it live."
    }

    private func repositoryRow(_ remote: GitHubRepository) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(remote.name).fontWeight(.semibold)
                if remote.isEmpty {
                    Text("Empty")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(StoplightStatus.green.color.opacity(0.18), in: Capsule())
                        .foregroundStyle(StoplightStatus.green.color)
                } else {
                    Text("Has history")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(remote.isPrivate ? "Private" : "Public")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(remote.nameWithOwner)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func noticeBanner(_ notice: String) -> some View {
        Label(notice, systemImage: "info.circle")
            .font(.caption)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }

    private func errorBanner(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(error, systemImage: "exclamationmark.cloud")
                .font(.caption)
                .foregroundStyle(StoplightStatus.red.color)
            HStack {
                Button("Try Again") { model.scanGitHub() }
                    .disabled(model.isScanningGitHub)
                if !model.gitHubAuthState.isAuthenticated {
                    Button("Sign In Securely…") { model.beginGitHubSignIn() }
                }
            }
            .controlSize(.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StoplightStatus.red.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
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
                PreviewRow(label: "Remote state", value: preview.remoteStateDescription)
            }
            .padding(14)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))

            if preview.canConnect {
                Label(preview.consequence, systemImage: "exclamationmark.shield")
                    .font(.callout)
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            }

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

    /// Accepts plain names, owner/name paths, and pasted GitHub URLs
    /// (https, ssh, or git@ forms, with or without a trailing .git).
    private var normalizedSearchText: String {
        var value = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        value = GitHubInventoryService.normalizedRemote(value)
        for prefix in ["https://github.com/", "http://github.com/", "github.com/", "www.github.com/"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        return value
    }

    private var eligibleRepositories: [GitHubRepository] {
        let query = normalizedSearchText
        return model.gitHubRepositories
            .filter { remote in
                guard !remote.isArchived else { return false }
                // Hide a repository only when it is already the origin of a
                // DIFFERENT monitored project; if it matches this local folder,
                // show it so the preview can explain the state.
                if let monitored = model.monitoredRepository(matching: remote), monitored.id != repository.id {
                    return false
                }
                guard !query.isEmpty else { return true }
                return remote.name.localizedCaseInsensitiveContains(query)
                    || remote.nameWithOwner.localizedCaseInsensitiveContains(query)
            }
            .sorted { lhs, rhs in
                if lhs.isEmpty != rhs.isEmpty { return lhs.isEmpty }
                let left = lhs.updatedDate ?? .distantPast
                let right = rhs.updatedDate ?? .distantPast
                if left != right { return left > right }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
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
