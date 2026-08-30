import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Project health at a glance")
                        .font(.largeTitle.weight(.bold))
                    Text("RepoWatch monitors automatically and runs only the Git actions you explicitly preview and confirm. It never deploys or changes database state.")
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    SummaryTile(status: .green, count: model.counts[.green, default: 0])
                    SummaryTile(status: .yellow, count: model.counts[.yellow, default: 0])
                    SummaryTile(status: .red, count: model.counts[.red, default: 0])
                    SummaryTile(status: .unknown, count: model.counts[.unknown, default: 0])
                }

                if model.isAutoUpdating {
                    Label("Safe sync in progress…", systemImage: "arrow.triangle.2.circlepath")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if let summary = model.lastAutoUpdateSummary {
                    Label(summary, systemImage: "arrow.triangle.2.circlepath")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if model.repositories.isEmpty {
                    ContentUnavailableView {
                        Label("No projects yet", systemImage: "folder.badge.plus")
                    } description: {
                        Text("Add a local Git repository to begin monitoring it.")
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(model.repositories.sorted(by: sortRepositories)) { repository in
                            OverviewRepositoryCard(repository: repository)
                        }
                    }
                }
            }
            .padding(28)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func sortRepositories(_ lhs: RepositoryRecord, _ rhs: RepositoryRecord) -> Bool {
        let left = model.snapshot(for: lhs).status.severity
        let right = model.snapshot(for: rhs).status.severity
        if left != right { return left > right }
        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }
}

private struct OverviewRepositoryCard: View {
    @EnvironmentObject private var model: AppModel
    let repository: RepositoryRecord

    var snapshot: RepositorySnapshot { model.snapshot(for: repository) }

    var body: some View {
        Button {
            model.selectedRepositoryID = repository.id
        } label: {
            HStack(spacing: 16) {
                StatusDot(status: snapshot.status, size: 18)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(repository.name)
                            .font(.headline)
                        if let branch = snapshot.branch {
                            Text(branch)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                    Text(snapshot.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                HStack(spacing: 7) {
                    ForEach(snapshot.integrations.filter(\.isActive)) { integration in
                        IntegrationBadge(integration: integration)
                    }
                }
                Text(snapshot.scannedAt.repoWatchRelative)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(width: 84, alignment: .trailing)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(Rectangle())
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(snapshot.status.color.opacity(0.14), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}
