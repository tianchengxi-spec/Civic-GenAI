import SwiftUI
import AppKit

@main
struct VoiceGardenApp: App {
    // Single shared GardenState across both windows
    @State private var state = GardenState()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("VoiceGarden") {
            ContentView()
                .environment(state)
        }
        .defaultSize(width: 1100, height: 640)
        .commands {
            CommandGroup(after: .newItem) {
                SubmissionWindowMenuItem()
            }
        }

        Window("Submit a Reading Interest", id: "submit-voice") {
            IdeaSubmissionView()
                .environment(state)
        }
        .defaultSize(width: 480, height: 600)
        .windowResizability(.contentMinSize)
    }
}

/// Menu item to open the submission window from the main menu (File ▸ Submit a Voice)
private struct SubmissionWindowMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Submit a Reading Interest…") {
            openWindow(id: "submit-voice")
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])
    }
}
