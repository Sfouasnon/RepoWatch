import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading) {
            Text("RepoWatch")
                .font(.headline)
            if model.repositories.isEmpty {
                Text("No projects configured")
                    .foregroundStyle(.secondary)
            } else {
                ForEach([StoplightStatus.red, .yellow, .green]) { status in
                    Label("\(model.counts[status, default: 0]) \(status.label)", systemImage: "circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(status.color)
                }
            }
            Divider()
            Button("Open RepoWatch") {
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
            Button("Scan All") { model.scanAll() }
                .disabled(model.repositories.isEmpty)
            Divider()
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
    }
}
