import Foundation

actor RepositoryOperationCoordinator {
    static let shared = RepositoryOperationCoordinator()

    private var activePaths: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func withExclusiveAccess<T: Sendable>(
        to repositoryPath: String,
        _ operation: @Sendable () async -> T
    ) async -> T {
        let path = URL(fileURLWithPath: repositoryPath).standardizedFileURL.path
        await acquire(path)
        let result = await operation()
        release(path)
        return result
    }

    private func acquire(_ path: String) async {
        guard activePaths.contains(path) else {
            activePaths.insert(path)
            return
        }
        await withCheckedContinuation { continuation in
            waiters[path, default: []].append(continuation)
        }
    }

    private func release(_ path: String) {
        guard var queued = waiters[path], !queued.isEmpty else {
            activePaths.remove(path)
            waiters.removeValue(forKey: path)
            return
        }
        let next = queued.removeFirst()
        waiters[path] = queued
        next.resume()
    }
}
