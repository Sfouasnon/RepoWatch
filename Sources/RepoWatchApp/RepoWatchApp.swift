import AppKit
import SwiftUI

final class RepoWatchAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        if let iconURL = Self.appIconURL, let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    /// The packaged app finds AppIcon.icns in its bundle; `swift run` and bare
    /// debug binaries find it in the SwiftPM resource bundle that is built next
    /// to the executable. Never crashes if neither exists.
    private static var appIconURL: URL? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            return url
        }
        guard let executableDirectory = Bundle.main.executableURL?.deletingLastPathComponent() else {
            return nil
        }
        let candidate = executableDirectory
            .appendingPathComponent("RepoWatch_RepoWatchApp.bundle")
            .appendingPathComponent("AppIcon.icns")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}

@main
struct RepoWatchApp: App {
    @NSApplicationDelegateAdaptor(RepoWatchAppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("RepoWatch", id: "main") {
            ContentView()
                .environmentObject(model)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            RepoWatchHelpCommands()
        }

        Window("RepoWatch Help", id: "help") {
            RepoWatchHelpView()
        }
        .defaultSize(width: 980, height: 760)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
        } label: {
            Image(systemName: menuBarSymbol)
        }
    }

    private var menuBarSymbol: String {
        if model.counts[.red, default: 0] > 0 { return "exclamationmark.circle.fill" }
        if model.counts[.yellow, default: 0] > 0 { return "circle.lefthalf.filled" }
        return "checkmark.circle.fill"
    }
}
