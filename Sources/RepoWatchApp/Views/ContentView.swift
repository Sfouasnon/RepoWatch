import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var model: AppModel
    @State private var showingDeleteConfirmation = false
    @State private var showingGitHubRepositories = false

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            if let selectedID = model.selectedRepositoryID,
               let repository = model.repositories.first(where: { $0.id == selectedID }) {
                RepositoryDetailView(repository: repository)
            } else {
                OverviewView()
            }
        }
        .frame(minWidth: 1040, minHeight: 680)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Automatic scan", selection: $model.scanInterval) {
                        ForEach(ScanInterval.allCases) { interval in
                            Text(interval.label).tag(interval)
                        }
                    }
                } label: {
                    Label(model.scanInterval.label, systemImage: "clock.arrow.circlepath")
                }
                .help("Automatic scan interval while RepoWatch is running")

                Button {
                    model.scanAll()
                } label: {
                    Label("Scan All", systemImage: "arrow.clockwise")
                }
                .disabled(model.repositories.isEmpty)

                Button {
                    showingGitHubRepositories = true
                    model.scanGitHub()
                } label: {
                    Label("GitHub Repositories", systemImage: "cloud")
                }

                Button {
                    chooseRepository()
                } label: {
                    Label("Add Project", systemImage: "plus")
                }

                Button {
                    openWindow(id: "help")
                } label: {
                    Label("RepoWatch Help", systemImage: "questionmark.circle")
                }

                Button(role: .destructive) {
                    showingDeleteConfirmation = true
                } label: {
                    Label("Remove Project", systemImage: "trash")
                }
                .disabled(model.selectedRepositoryID == nil)
            }
        }
        .confirmationDialog(
            "Remove this project from RepoWatch?",
            isPresented: $showingDeleteConfirmation
        ) {
            Button("Remove from RepoWatch", role: .destructive) {
                model.removeSelectedRepository()
            }
        } message: {
            Text("The local project and its files will not be deleted.")
        }
        .sheet(isPresented: $showingGitHubRepositories) {
            GitHubRepositoriesView()
                .environmentObject(model)
        }
        .task {
            if !model.repositories.isEmpty {
                model.scanAll()
            }
        }
        .task(id: model.scanInterval) {
            guard let seconds = model.scanInterval.seconds else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled { model.scanAll() }
            }
        }
    }

    private func chooseRepository() {
        let panel = NSOpenPanel()
        panel.title = "Add a Git repository"
        panel.prompt = "Add Project"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            model.addRepository(at: url)
        }
    }
}
