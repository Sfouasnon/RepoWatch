import AppKit
import Combine
import Foundation

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var repositories: [RepositoryRecord]
    @Published private(set) var snapshots: [UUID: RepositorySnapshot]
    @Published private(set) var snapshotHistory: [UUID: [RepositorySnapshot]]
    @Published var selectedRepositoryID: UUID?
    @Published var scanInterval: ScanInterval {
        didSet { persist() }
    }
    @Published var notificationsEnabled: Bool {
        didSet {
            persist()
            if notificationsEnabled {
                Task { _ = await notificationService.requestAuthorization() }
            }
        }
    }
    @Published private(set) var scanningRepositoryIDs: Set<UUID> = []
    @Published private(set) var gitHubRepositories: [GitHubRepository] = []
    @Published private(set) var gitHubOwner: String?
    @Published private(set) var gitHubScannedAt: Date?
    @Published private(set) var isScanningGitHub = false
    @Published private(set) var cloningGitHubRepositoryIDs: Set<String> = []
    @Published var gitHubError: String?
    @Published var gitHubNotice: String?
    @Published var persistenceError: String?
    @Published private(set) var gitHubAuthState: GitHubAuthState = .unknown
    @Published var autoUpdateEnabled: Bool {
        didSet { persist() }
    }
    @Published private(set) var isAutoUpdating = false
    @Published private(set) var autoUpdatingRepositoryIDs: Set<UUID> = []
    @Published var autoUpdateReport: String?
    @Published private(set) var lastAutoUpdateSummary: String?

    private let scanner = RepositoryScanner()
    private let gitActionService = GitActionService()
    private let gitHubInventoryService = GitHubInventoryService()
    private let gitHubAccountService = GitHubAccountService()
    private let store = PersistenceStore()
    private let notificationService = NotificationService()

    init() {
        let persisted = store.load()
        repositories = persisted.repositories
        snapshots = Dictionary(uniqueKeysWithValues: persisted.snapshots.map { ($0.repositoryID, $0) })
        snapshotHistory = Dictionary(grouping: persisted.snapshotHistory ?? [], by: \.repositoryID)
        scanInterval = persisted.scanInterval
        notificationsEnabled = persisted.notificationsEnabled ?? false
        autoUpdateEnabled = persisted.autoUpdateEnabled ?? false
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
        snapshotHistory.removeValue(forKey: selectedRepositoryID)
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
            apply(result, for: repository)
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
                    if let repository = repositories.first(where: { $0.id == result.repositoryID }) {
                        apply(result, for: repository)
                    }
                    scanningRepositoryIDs.remove(result.repositoryID)
                }
            }
            if autoUpdateEnabled {
                syncAll(automatic: true)
            }
        }
    }

    /// Repositories whose latest snapshot shows a safe, strictly-behind
    /// fast-forward candidate: an upstream exists, nothing is ahead, and no
    /// tracked file is modified. Untracked files never block an update.
    var updateEligibleRepositories: [RepositoryRecord] {
        repositories.filter { repository in
            guard repository.autoUpdateEnabled,
                  !scanningRepositoryIDs.contains(repository.id),
                  let snapshot = snapshots[repository.id] else { return false }
            return snapshot.behindCount > 0
                && snapshot.aheadCount == 0
                && snapshot.modifiedCount == 0
        }
    }

    /// Repositories with committed local work that can be published without
    /// force: strictly ahead of an existing upstream, or a branch that has an
    /// origin but was never pushed (the sync creates its upstream). Protected
    /// branches are attempted only so the guarded Push preview can explain or,
    /// for a verified-empty repository, perform the one-time bootstrap publish.
    var publishEligibleRepositories: [RepositoryRecord] {
        repositories.filter { repository in
            guard repository.autoUpdateEnabled,
                  !scanningRepositoryIDs.contains(repository.id),
                  let snapshot = snapshots[repository.id],
                  snapshot.remoteURL != nil,
                  snapshot.branch != nil,
                  snapshot.headSHA != nil else { return false }
            if snapshot.upstreamSHA == nil { return true }
            return snapshot.aheadCount > 0 && snapshot.behindCount == 0
        }
    }

    /// Work that exists only in this Mac's working trees: modified or
    /// untracked files are in no commit, so no push can back them up.
    private func backupExposureSummary() -> String? {
        let exposed = repositories.filter { repository in
            guard let snapshot = snapshots[repository.id] else { return false }
            return snapshot.modifiedCount > 0 || snapshot.untrackedCount > 0
        }
        guard !exposed.isEmpty else { return nil }
        return "Not yet in any commit (exists only on this Mac): \(exposed.map(\.name).joined(separator: ", ")). Use Add and Commit to make it publishable."
    }

    /// Explains, per reason, why nothing qualified, so an empty Sync All run
    /// is verifiable instead of vague.
    private func noSyncCandidatesSummary() -> String {
        var upToDate = 0
        var behindWithChanges = 0
        var diverged = 0
        var noRemote = 0
        var unscanned = 0
        var optedOut = 0
        for repository in repositories {
            guard repository.autoUpdateEnabled else { optedOut += 1; continue }
            guard let snapshot = snapshots[repository.id], snapshot.scannedAt != .distantPast else { unscanned += 1; continue }
            if snapshot.remoteURL == nil {
                noRemote += 1
            } else if snapshot.aheadCount > 0 && snapshot.behindCount > 0 {
                diverged += 1
            } else if snapshot.behindCount > 0 && snapshot.modifiedCount > 0 {
                behindWithChanges += 1
            } else {
                upToDate += 1
            }
        }
        var parts: [String] = []
        if upToDate > 0 { parts.append("\(upToDate) in sync with GitHub") }
        if behindWithChanges > 0 { parts.append("\(behindWithChanges) behind GitHub but holding modified files") }
        if diverged > 0 { parts.append("\(diverged) with both local and GitHub commits (needs a reviewed merge)") }
        if noRemote > 0 { parts.append("\(noRemote) with no GitHub remote (use Connect GitHub)") }
        if unscanned > 0 { parts.append("\(unscanned) not scanned yet") }
        if optedOut > 0 { parts.append("\(optedOut) opted out of auto-sync") }
        let exposure = backupExposureSummary().map { " " + $0 } ?? ""
        guard !parts.isEmpty else { return "No monitored repositories." + exposure }
        return "Nothing to sync: \(parts.joined(separator: ", ")).\(exposure)"
    }

    private func reasonText(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// One safe sweep in both directions through the same guarded
    /// prepare/execute pipelines as the manual actions: fast-forwards
    /// strictly-behind repositories, then publishes committed work on
    /// non-protected branches without force. Each repository is re-verified
    /// (fetch, upstream, locks, unfinished operations, HEAD, state
    /// fingerprint, remote SHA) immediately before its action, one at a time.
    /// Nothing is ever staged, committed, merged, rebased, or force-pushed.
    func syncAll(automatic: Bool = false) {
        guard !isAutoUpdating else { return }
        let pulls = updateEligibleRepositories
        let pushes = publishEligibleRepositories
        guard !pulls.isEmpty || !pushes.isEmpty else {
            if !automatic {
                autoUpdateReport = noSyncCandidatesSummary()
            }
            return
        }
        isAutoUpdating = true
        Task {
            var pulled: [String] = []
            var published: [String] = []
            var skipped: [String] = []

            for repository in pulls {
                autoUpdatingRepositoryIDs.insert(repository.id)
                let preview = await gitActionService.prepare(.fastForward, for: repository)
                if preview.canExecute {
                    let result = await gitActionService.execute(preview: preview, input: GitActionInput(), repository: repository)
                    if result.succeeded {
                        pulled.append(repository.name)
                    } else {
                        skipped.append("\(repository.name) — \(reasonText(result.detail))")
                    }
                } else {
                    skipped.append("\(repository.name) — \(reasonText(preview.blocker ?? "not currently eligible"))")
                }
                autoUpdatingRepositoryIDs.remove(repository.id)
                scan(repository)
            }

            for repository in pushes {
                autoUpdatingRepositoryIDs.insert(repository.id)
                let preview = await gitActionService.prepare(.push, for: repository)
                if preview.canExecute {
                    let result = await gitActionService.execute(preview: preview, input: GitActionInput(), repository: repository)
                    if result.succeeded {
                        published.append("\(repository.name) (\(preview.currentBranch))")
                    } else {
                        skipped.append("\(repository.name) — \(reasonText(result.detail))")
                    }
                } else {
                    skipped.append("\(repository.name) — \(reasonText(preview.blocker ?? "not currently eligible"))")
                }
                autoUpdatingRepositoryIDs.remove(repository.id)
                scan(repository)
            }

            var parts: [String] = []
            if !pulled.isEmpty {
                parts.append("Fast-forwarded from GitHub: \(pulled.joined(separator: ", ")).")
            }
            if !published.isEmpty {
                parts.append("Published to GitHub: \(published.joined(separator: ", ")).")
            }
            if !skipped.isEmpty {
                parts.append("Left unchanged: \(skipped.joined(separator: "; ")).")
            }
            if let exposure = backupExposureSummary() {
                parts.append(exposure)
            }
            let summary = parts.isEmpty ? "Everything is already in sync." : parts.joined(separator: " ")
            lastAutoUpdateSummary = "\(Date().formatted(date: .abbreviated, time: .shortened)) — \(summary)"
            if !automatic {
                autoUpdateReport = summary
            }
            if automatic, notificationsEnabled, !pulled.isEmpty || !published.isEmpty || !skipped.isEmpty {
                await notificationService.notifyAutoUpdate(summary: summary)
            }
            isAutoUpdating = false
        }
    }

    func scanGitHub() {
        guard !isScanningGitHub else { return }
        isScanningGitHub = true
        gitHubError = nil
        Task {
            gitHubAuthState = await gitHubAccountService.status()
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

    func beginGitHubSignIn() {
        Task {
            let state = await gitHubAccountService.status()
            gitHubAuthState = state
            guard state.isCLIAvailable else {
                gitHubError = "GitHub CLI (gh) is not installed, so the secure browser sign-in cannot start. Install it with \"brew install gh\" and try again."
                return
            }
            let script = #"tell application "Terminal" to do script "gh auth login --web --git-protocol https && gh auth setup-git --hostname github.com""#
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            if let error {
                gitHubError = "The sign-in helper could not be opened: \(error.description)"
            } else {
                gitHubNotice = "Finish the secure browser sign-in in Terminal, then choose Refresh. RepoWatch will not receive or store your password or token."
            }
        }
    }

    func configureGitHubCredentials() {
        Task {
            let result = await gitHubAccountService.configureGitCredentials()
            gitHubNotice = result.succeeded ? "Git is configured to use the securely stored GitHub CLI credentials." : nil
            gitHubError = result.succeeded ? nil : (result.stderr.trimmed.isEmpty ? result.stdout.trimmed : result.stderr.trimmed)
            gitHubAuthState = await gitHubAccountService.status()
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
        persistenceError = store.save(PersistedState(
            repositories: repositories,
            snapshots: Array(snapshots.values),
            scanInterval: scanInterval,
            snapshotHistory: snapshotHistory.values.flatMap { $0 },
            notificationsEnabled: notificationsEnabled,
            autoUpdateEnabled: autoUpdateEnabled
        ))
    }

    private func apply(_ snapshot: RepositorySnapshot, for repository: RepositoryRecord) {
        let previous = snapshots[repository.id]
        snapshots[repository.id] = snapshot
        var history = snapshotHistory[repository.id, default: []]
        if history.last?.status != snapshot.status || history.last?.summary != snapshot.summary {
            history.append(snapshot)
            if history.count > 30 { history.removeFirst(history.count - 30) }
            snapshotHistory[repository.id] = history
        }
        persist()
        if notificationsEnabled,
           snapshot.status.severity >= StoplightStatus.yellow.severity,
           (previous == nil || snapshot.status.severity > previous!.status.severity) {
            Task { await notificationService.notify(repository: repository, snapshot: snapshot) }
        }
    }
}
