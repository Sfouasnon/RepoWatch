import Foundation
import UserNotifications

struct NotificationService: Sendable {
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) == true
    }

    func notify(repository: RepositoryRecord, snapshot: RepositorySnapshot) async {
        let content = UNMutableNotificationContent()
        content.title = "\(repository.name) needs attention"
        content.body = snapshot.summary
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "repowatch-\(repository.id.uuidString)-\(Int(snapshot.scannedAt.timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    func notifyAutoUpdate(summary: String) async {
        let content = UNMutableNotificationContent()
        content.title = "RepoWatch sync"
        content.body = summary
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "repowatch-autoupdate-\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
}
