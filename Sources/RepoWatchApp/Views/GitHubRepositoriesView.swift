import AppKit
import SwiftUI

struct GitHubRepositoriesView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case monitored = "Monitored"
        case cloudOnly = "GitHub only"
        case archived = "Archived"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @State private var searchText = ""
    @State private var filter: Filter = .all
    @State private var cloneCandidate: GitHubRepository?
    @State private var cloneParent: URL?
    @State private var showingCloneConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            controls
            Divider()
            content
        }
        .frame(width: 900, height: 680)
        .task {
            if model.gitHubRepositories.isEmpty { model.scanGitHub() }
        }
        .confirmationDialog(
            "Clone this GitHub repository?",
            isPresented: $showingCloneConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clone and Monitor") {
                if let repository = cloneCandidate, let parent = cloneParent {
                    model.cloneGitHubRepository(repository, into: parent)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let repository = cloneCandidate, let parent = cloneParent {
                Text("\(repository.nameWithOwner) will be cloned into \(parent.appendingPathComponent(repository.name).path). Existing folders are never overwritten.")
            }
        }
        .alert("GitHub", isPresented: Binding(
            get: { model.gitHubError != nil || model.gitHubNotice != nil },
            set: { if !$0 { model.gitHubError = nil; model.gitHubNotice = nil } }
        )) {
            Button("OK") {
                model.gitHubError = nil
                model.gitHubNotice = nil
            }
        } message: {
            Text(model.gitHubError ?? model.gitHubNotice ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "cloud")
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text("GitHub repositories").font(.headline)
                Text(ownerSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.gitHubAuthState.isAuthenticated {
                VStack(alignment: .trailing, spacing: 2) {
                    Label(model.gitHubAuthState.login.map { "@\($0)" } ?? "Authenticated", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(StoplightStatus.green.color)
                    Text(model.gitHubAuthState.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Button("Configure Git", systemImage: "key") { model.configureGitHubCredentials() }
            } else {
                Button("Sign In Securely…", systemImage: "person.badge.key") { model.beginGitHubSignIn() }
            }
            if model.isScanningGitHub {
                ProgressView().controlSize(.small)
            }
            Button("Refresh", systemImage: "arrow.clockwise") { model.scanGitHub() }
                .disabled(model.isScanningGitHub)
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(18)
    }

    private var controls: some View {
        HStack(spacing: 14) {
            TextField("Search repositories", text: $searchText)
                .textFieldStyle(.roundedBorder)
            Picker("Filter", selection: $filter) {
                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 390)
        }
        .padding(14)
    }

    @ViewBuilder
    private var content: some View {
        if model.isScanningGitHub && model.gitHubRepositories.isEmpty {
            ProgressView("Scanning GitHub…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.gitHubError, model.gitHubRepositories.isEmpty {
            ContentUnavailableView {
                Label("GitHub scan failed", systemImage: "exclamationmark.cloud")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again") { model.scanGitHub() }
            }
        } else if filteredRepositories.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            List(filteredRepositories) { repository in
                GitHubRepositoryRow(repository: repository) {
                    revealLocal(repository)
                } cloneAction: {
                    chooseCloneDestination(for: repository)
                }
                .environmentObject(model)
            }
            .listStyle(.inset)
        }
    }

    private var filteredRepositories: [GitHubRepository] {
        model.gitHubRepositories.filter { repository in
            let matchesSearch = searchText.isEmpty
                || repository.name.localizedCaseInsensitiveContains(searchText)
                || repository.nameWithOwner.localizedCaseInsensitiveContains(searchText)
                || (repository.description?.localizedCaseInsensitiveContains(searchText) ?? false)
            guard matchesSearch else { return false }
            switch filter {
            case .all: return true
            case .monitored: return model.monitoredRepository(matching: repository) != nil
            case .cloudOnly: return model.monitoredRepository(matching: repository) == nil && !repository.isArchived
            case .archived: return repository.isArchived
            }
        }
    }

    private var ownerSummary: String {
        let owner = model.gitHubOwner.map { "@\($0)" } ?? "Authenticated account"
        let count = model.gitHubRepositories.count
        let date = model.gitHubScannedAt.map { " · scanned \($0.repoWatchRelative)" } ?? ""
        return "\(owner) · \(count) repositor\(count == 1 ? "y" : "ies")\(date)"
    }

    private func revealLocal(_ remote: GitHubRepository) {
        guard let local = model.monitoredRepository(matching: remote) else { return }
        model.selectedRepositoryID = local.id
        dismiss()
    }

    private func chooseCloneDestination(for repository: GitHubRepository) {
        let panel = NSOpenPanel()
        panel.title = "Choose where to clone \(repository.name)"
        panel.prompt = "Choose Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            cloneCandidate = repository
            cloneParent = url
            showingCloneConfirmation = true
        }
    }
}

private struct GitHubRepositoryRow: View {
    @EnvironmentObject private var model: AppModel
    let repository: GitHubRepository
    let localAction: () -> Void
    let cloneAction: () -> Void

    private var local: RepositoryRecord? { model.monitoredRepository(matching: repository) }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: repository.isArchived ? "archivebox" : (repository.isPrivate ? "lock.fill" : "shippingbox"))
                .font(.title3)
                .foregroundStyle(repository.isArchived ? .secondary : .primary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(repository.name).font(.headline)
                    if repository.isFork { Text("Fork").badgeStyle() }
                    if repository.isEmpty { Text("Empty").badgeStyle() }
                    Text(repository.isPrivate ? "Private" : "Public").badgeStyle()
                }
                if let description = repository.description, !description.isEmpty {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 12) {
                    if let language = repository.primaryLanguage?.name {
                        Label(language, systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    if let branch = repository.defaultBranchName {
                        Label(branch, systemImage: "arrow.triangle.branch")
                    }
                    if let pushed = repository.pushedDate {
                        Label("Pushed \(pushed.repoWatchRelative)", systemImage: "clock")
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            Spacer()
            if let local {
                Button("Monitored", systemImage: "checkmark.circle.fill", action: localAction)
                    .foregroundStyle(StoplightStatus.green.color)
                    .help(local.path)
            } else if repository.isArchived {
                Text("Archived").foregroundStyle(.secondary)
            } else if model.cloningGitHubRepositoryIDs.contains(repository.id) {
                ProgressView("Cloning…").controlSize(.small)
            } else {
                Button("Clone…", systemImage: "arrow.down.to.line", action: cloneAction)
            }
            Button {
                if let url = URL(string: repository.url) { NSWorkspace.shared.open(url) }
            } label: {
                Image(systemName: "arrow.up.right.square")
            }
            .buttonStyle(.borderless)
            .help("Open on GitHub")
        }
        .padding(.vertical, 7)
    }
}

private extension View {
    func badgeStyle() -> some View {
        font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }
}
