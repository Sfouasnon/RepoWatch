import SwiftUI

struct RepositoryDetailView: View {
    @EnvironmentObject private var model: AppModel
    let repository: RepositoryRecord
    @State private var presentedAction: GitActionKind?
    @State private var showingGitHubConnection = false
    @State private var showingGitIgnore = false
    @State private var gitIgnoreInitialRules: [String] = []
    @State private var pendingFolderReplacement: RepositoryRecommendation?

    private var snapshot: RepositorySnapshot { model.snapshot(for: repository) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                recommendations
                gitActions
                metrics
                integrations
                findings
                history
                settings
            }
            .padding(28)
        }
        .navigationTitle(repository.name)
        .sheet(item: $presentedAction) { action in
            GitActionDialog(action: action, repository: repository) {
                model.scan(repository)
            }
        }
        .sheet(isPresented: $showingGitHubConnection) {
            ConnectGitHubView(repository: repository)
                .environmentObject(model)
        }
        .sheet(isPresented: $showingGitIgnore) {
            GitIgnoreView(repository: repository, initialRules: gitIgnoreInitialRules) {
                model.scan(repository)
            }
        }
        .alert(item: $pendingFolderReplacement) { recommendation in
            Alert(
                title: Text("Replace the monitored folder?"),
                message: Text("RepoWatch will monitor \(recommendation.targetPath ?? "the nested repository") instead of \(repository.path). No files will be moved, deleted, committed, or pushed."),
                primaryButton: .default(Text("Use Nested Repository")) {
                    replaceMonitoredFolder(using: recommendation)
                },
                secondaryButton: .cancel()
            )
        }
    }

    private var gitActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Git actions")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text("Every change is previewed first")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 170))], spacing: 8) {
                ForEach(GitActionKind.allCases) { action in
                    Button {
                        presentedAction = action
                    } label: {
                        Label(action.title, systemImage: action.symbol)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .frame(maxWidth: .infinity)
                }
                Button {
                    gitIgnoreInitialRules = []
                    showingGitIgnore = true
                } label: {
                    Label("Git Ignore", systemImage: "eye.slash")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .frame(maxWidth: .infinity)
            }
            Label("Safe publish flow: Branch → Add → Commit → Push → Draft PR → Merge after review", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var recommendations: some View {
        if !snapshot.suggestedActions.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Recommended next steps")
                        .font(.title2.weight(.semibold))
                    Spacer()
                    Text("Deterministic checks — no AI")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(snapshot.suggestedActions) { recommendation in
                    RecommendationCard(recommendation: recommendation) {
                        apply(recommendation)
                    }
                }
            }
        }
    }

    private func apply(_ recommendation: RepositoryRecommendation) {
        switch recommendation.kind {
        case .nestedRepository:
            pendingFolderReplacement = recommendation
        case .ignorePattern:
            gitIgnoreInitialRules = recommendation.pattern.map { [$0] } ?? []
            showingGitIgnore = true
        case .reviewLockfile:
            presentedAction = .status
        }
    }

    private func replaceMonitoredFolder(using recommendation: RepositoryRecommendation) {
        guard let targetPath = recommendation.targetPath else { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: targetPath, isDirectory: &isDirectory), isDirectory.boolValue else { return }
        var updated = repository
        updated.path = URL(fileURLWithPath: targetPath).standardizedFileURL.path
        model.updateRepository(updated)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 18) {
            StatusDot(status: snapshot.status, size: 26)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Text(repository.name)
                        .font(.largeTitle.weight(.bold))
                    StatusBadge(status: snapshot.status)
                }
                Text(snapshot.summary)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text(repository.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
            Spacer()
            if snapshot.remoteURL == nil {
                Button("Connect GitHub", systemImage: "link.badge.plus") {
                    showingGitHubConnection = true
                }
                .buttonStyle(.bordered)
            }
            if model.scanningRepositoryIDs.contains(repository.id) {
                ProgressView("Checking…")
                    .controlSize(.small)
            } else {
                Button("Scan Now", systemImage: "arrow.clockwise") {
                    model.scan(repository)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var metrics: some View {
        HStack(spacing: 10) {
            Metric(label: "Branch", value: snapshot.branch ?? "—", monospaced: true)
            Metric(label: "Ahead", value: "\(snapshot.aheadCount)")
            Metric(label: "Behind", value: "\(snapshot.behindCount)")
            Metric(label: "Modified", value: "\(snapshot.modifiedCount)")
            Metric(label: "Untracked", value: "\(snapshot.untrackedCount)")
            Metric(label: "Last checked", value: snapshot.scannedAt.repoWatchRelative)
        }
    }

    private var integrations: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connected systems")
                .font(.title2.weight(.semibold))
            HStack(spacing: 10) {
                ForEach(snapshot.integrations) { integration in
                    IntegrationCard(integration: integration)
                }
            }
        }
    }

    private var findings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Findings")
                .font(.title2.weight(.semibold))
            if snapshot.findings.isEmpty {
                Label("No issues found", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(StoplightStatus.green.color)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(snapshot.findings) { finding in
                    HStack(alignment: .top, spacing: 12) {
                        StatusDot(status: finding.status, size: 11)
                            .padding(.top, 4)
                        Image(systemName: finding.kind.symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(finding.title).fontWeight(.semibold)
                            Text(finding.detail)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
                }
            }
        }
    }

    @ViewBuilder
    private var history: some View {
        let entries = Array((model.snapshotHistory[repository.id] ?? []).suffix(8).reversed())
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Recent health changes").font(.title2.weight(.semibold))
                ForEach(entries) { entry in
                    HStack(spacing: 10) {
                        StatusDot(status: entry.status, size: 9)
                        Text(entry.scannedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption.monospaced())
                            .frame(width: 145, alignment: .leading)
                        Text(entry.summary).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Higher-level checks")
                .font(.title2.weight(.semibold))
            ToggleRow(
                title: "Vercel production",
                detail: "Compare the latest production deployment commit with GitHub.",
                isOn: binding(for: \RepositoryRecord.checkVercel)
            )
            ToggleRow(
                title: "Supabase migrations",
                detail: "Compare local migration files with the linked remote migration history.",
                isOn: binding(for: \RepositoryRecord.checkSupabase)
            )
            ToggleRow(
                title: "Safe auto-sync",
                detail: "Allow Sync All and post-scan auto-syncs to fast-forward this repository when it is strictly behind, and to publish committed work without force. Never stages, commits, merges, or rebases; protected branches are never overwritten.",
                isOn: binding(for: \RepositoryRecord.autoUpdateEnabled)
            )
        }
    }

    private func binding(for keyPath: WritableKeyPath<RepositoryRecord, Bool>) -> Binding<Bool> {
        Binding(
            get: { repository[keyPath: keyPath] },
            set: { newValue in
                var updated = repository
                updated[keyPath: keyPath] = newValue
                model.updateRepository(updated)
            }
        )
    }
}

private struct RecommendationCard: View {
    let recommendation: RepositoryRecommendation
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: recommendation.kind.symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 5) {
                Text(recommendation.title).font(.headline)
                Text(recommendation.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 12)
            Button(recommendation.kind.actionLabel, action: action)
                .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.16)))
    }
}

private struct Metric: View {
    let label: String
    let value: String
    var monospaced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .body.monospaced() : .body)
                .fontWeight(.semibold)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct IntegrationCard: View {
    let integration: IntegrationResult

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: integration.kind.symbol)
                .font(.title3)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(integration.kind.rawValue).fontWeight(.semibold)
                    StatusDot(status: integration.status, size: 8)
                }
                Text(integration.title)
                    .font(.callout)
                if !integration.detail.isEmpty {
                    Text(integration.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(integration.status.color.opacity(0.15), lineWidth: 1)
        }
        .opacity(integration.isActive ? 1 : 0.65)
    }
}

private struct ToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: $isOn).labelsHidden()
        }
        .padding(13)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }
}
