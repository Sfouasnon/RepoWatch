import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List(selection: $model.selectedRepositoryID) {
            Section {
                Button {
                    model.selectedRepositoryID = nil
                } label: {
                    Label("Overview", systemImage: "square.grid.2x2")
                }
                .buttonStyle(.plain)
            }

            Section("Projects") {
                ForEach(model.repositories) { repository in
                    let snapshot = model.snapshot(for: repository)
                    HStack(spacing: 10) {
                        StatusDot(status: snapshot.status)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(repository.name)
                                .fontWeight(.medium)
                                .lineLimit(1)
                            Text(snapshot.branch ?? "Not checked")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if model.scanningRepositoryIDs.contains(repository.id) {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                    .tag(repository.id)
                    .contextMenu {
                        Button("Scan Now") { model.scan(repository) }
                        Button("Show in Finder") {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: repository.path)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("RepoWatch")
    }
}
