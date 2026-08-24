import AppKit
import SwiftUI

final class RepoWatchAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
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
