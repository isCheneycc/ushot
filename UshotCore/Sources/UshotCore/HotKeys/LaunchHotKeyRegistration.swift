import Foundation

/// Registers the persisted global shortcuts when the app launches.
///
/// Every saved or user-chosen shortcut keeps failing launch registration
/// strictly. The single exception is a Laser Pointer shortcut that was supplied
/// automatically and never persisted (factory defaults without a settings
/// document, or the schema-14 migration): if another application already owns
/// that combination, the binding is released and persisted as unassigned so
/// adding the new default can never prevent Ushot from starting. The tool stays available from the menu
/// bar and its shortcut can be assigned later in Settings.
@MainActor
public enum LaunchHotKeyRegistration {
    public enum Outcome: Equatable, Sendable {
        case registered
        case releasedAutomaticLaserPointerShortcut
    }

    public static func register(
        using manager: any GlobalHotKeyManaging,
        settingsStore: SettingsStore
    ) throws -> Outcome {
        do {
            try manager.register(settingsStore.settings.shortcuts.assignments)
            return .registered
        } catch ScreenshotAppError.shortcutConflict(action: .laserPointer, let status)
            where settingsStore.hasUnpersistedAutomaticLaserPointerShortcut
        {
            AppLog.hotKeys.notice(
                "Released the automatic Laser Pointer shortcut because the system rejected it at launch: status=\(status.map(String.init) ?? "none", privacy: .public)"
            )
            try settingsStore.releaseUnpersistedAutomaticLaserPointerShortcut()
            try manager.register(settingsStore.settings.shortcuts.assignments)
            return .releasedAutomaticLaserPointerShortcut
        }
    }
}
