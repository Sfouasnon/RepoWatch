import AppKit
import Combine
import Foundation

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var repositories: [RepositoryRecord]
    @Published private(set) var snapshots: [UUID: RepositorySnapshot]
    @Published var selectedRepositoryID: UUID?
    @Published var scanInterval: ScanInterval {
        didSet { persist() }
    }
    @Published private(set) var scanningRepositoryIDs: Set<UUID> = []
    @Published private(set) var gitHubRepositories: [GitHubRepository] = []
    @Published private(set) var gitHubOwner: String?
    @Published private(set) var gitHubScannedAt: Date?
    @Published private(set) var isScanningGitHub = false
    @Published private(set) var cloningGitHubRepositoryIDs: Set<String> = []
    @Published var gitHubError: String?
    @Published var gitHubNotice: String?

    private let scanner = RepositoryScanner()
    private let gitHubInventoryService = GitHubInventoryService()
    private let store = PersistenceStore()

    init() {
        let persisted = store.load()
        repositories = persisted.repositories
        snapshots = Dictionary(uniqueKeysWithValues: persisted.snapshots.map { ($0.repositoryID, $0) })
        scanInterval = persisted.scanInterval
    }

    var counts: [StoplightStatus: Int] {
        Dictionary(grouping: repositories) { repository in
            snapshot(for: repository).status
        }.mapValues(\.count)
    }

    func snapshot(for repository: RepositoryRecord) -> RepositorySnapshot {
        snapshots[repository.id] ?? .unknown(for: repository.id)
    }

    func addRepository(at url: URL) {
        let standardized = url.standardizedFileURL.path
        if let existing = repositories.first(where: { $0.path == standardized }) {
            selectedRepositoryID = existing.id
            return
        }

        let repository = RepositoryRecord(
            name: url.lastPathComponent,
            path: standardized
        )
        repositories.append(repository)
        repositories.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        selectedRepositoryID = repository.id
        persist()
        scan(repository)
    }

    func removeSelectedRepository() {
        guard let selectedRepositoryID else { return }
        repositories.removeAll { $0.id == selectedRepositoryID }
        snapshots.removeValue(forKey: selectedRepositoryID)
        self.selectedRepositoryID = nil
        persist()
    }

    func updateRepository(_ repository: RepositoryRecord) {
        guard let index = repositories.firstIndex(where: { $0.id == repository.id }) else { return }
        repositories[index] = repository
        persist()
        scan(repository)
    }

    func scan(_ repository: RepositoryRecord) {
        guard !scanningRepositoryIDs.contains(repository.id) else { return }
        scanningRepositoryIDs.insert(repository.id)
        Task {
            let result = await scanner.scan(repository)
            snapshots[repository.id] = result
            scanningRepositoryIDs.remove(repository.id)
            persist()
        }
    }

    func scanAll() {
        let pending = repositories.filter { !scanningRepositoryIDs.contains($0.id) }
        guard !pending.isEmpty else { return }
        pending.forEach { scanningRepositoryIDs.insert($0.id) }

        Task {
            await withTaskGroup(of: RepositorySnapshot.self) { group in
                for repository in pending {
                    group.addTask { [scanner] in
                        await scanner.scan(repository)
                    }
                }
                for await result in group {
                    snapshots[result.repositoryID] = result
                    scanningRepositoryIDs.remove(result.repositoryID)
                    persist()
                }
            }
        }
    }

    func scanGitHub() {
        guard !isScanningGitHub else { return }
        isScanningGitHub = true
        gitHubError = nil
        Task {
            do {
                let inventory = try await gitHubInventoryService.scan()
                gitHubOwner = inventory.owner
                gitHubRepositories = inventory.repositories
                gitHubScannedAt = inventory.scannedAt
            } catch {
                gitHubError = error.localizedDescription
            }
            isScanningGitHub = false
        }
    }

    func monitoredRepository(matching remote: GitHubRepository) -> RepositoryRecord? {
        let expected = GitHubInventoryService.normalizedRemote(remote.url)
        return repositories.first { repository in
            guard let actual = snapshots[repository.id]?.remoteURL else { return false }
            return GitHubInventoryService.normalizedRemote(actual) == expected
        }
    }

    func cloneGitHubRepository(_ repository: GitHubRepository, into parentDirectory: URL) {
        guard !cloningGitHubRepositoryIDs.contains(repository.id) else { return }
        cloningGitHubRepositoryIDs.insert(repository.id)
        gitHubError = nil
        gitHubNotice = nil
        Task {
            do {
                let result = try await gitHubInventoryService.clone(repository, into: parentDirectory)
                addRepository(at: result.localURL)
                gitHubNotice = "Cloned \(repository.nameWithOwner) and added it to RepoWatch."
            } catch {
                gitHubError = error.localizedDescription
            }
            cloningGitHubRepositoryIDs.remove(repository.id)
        }
    }

    private func persist() {
        store.save(PersistedState(
            repositories: repositories,
            snapshots: Array(snapshots.values),
            scanInterval: scanInterval
        ))
    }
}
