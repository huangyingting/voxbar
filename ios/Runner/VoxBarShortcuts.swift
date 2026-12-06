import Foundation
#if canImport(AppIntents)
import AppIntents

/**
 * iOS 16+ Siri, Shortcuts & iPhone Action Button integration ("Start VoxBar Recording").
 * Sets a pending launch action flag read by AppDelegate's `consumePendingQuickAction`.
 */
@available(iOS 16.0, *)
struct StartVoxBarRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Start VoxBar Recording"
    static var description = IntentDescription(
        "Opens VoxBar and immediately starts an offline meeting or voice note recording."
    )
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("quick_record", forKey: "voxbar_pending_quick_action")
        return .result()
    }
}

@available(iOS 16.0, *)
struct VoxBarAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartVoxBarRecordingIntent(),
            phrases: [
                "Start recording in \(.applicationName)",
                "Record meeting with \(.applicationName)",
                "用\(.applicationName)开始录音"
            ],
            shortTitle: "Start VoxBar Recording",
            systemImageName: "mic.fill"
        )
    }
}
#endif
