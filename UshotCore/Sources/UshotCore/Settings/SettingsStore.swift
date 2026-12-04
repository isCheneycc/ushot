import Combine
import Foundation

@MainActor
public final class SettingsStore: ObservableObject {
    public nonisolated static let storageKey = ProductIdentity.settingsStorageKey
    public nonisolated static let legacyStorageKey = ProductIdentity.legacySettingsStorageKey

    @Published public private(set) var settings: AppSettings
    @Published public private(set) var loadError: ScreenshotAppError?
    /// True while the Laser Pointer shortcut was supplied automatically and
    /// never persisted: factory defaults used because no document exists, or a
    /// binding the schema-14 migration added in memory. Launch registration
    /// may release only such a binding on a system conflict; every saved or
    /// user-chosen shortcut keeps its strict failure. A corrupt document is
    /// never overwritten here, so it does not qualify.
    public private(set) var hasUnpersistedAutomaticLaserPointerShortcut = false

    private let defaults: UserDefaults
    private let storageKey: String
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = SettingsStore.storageKey
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        self.encoder.outputFormatting = [.sortedKeys]

        guard let data = defaults.data(forKey: storageKey) else {
            self.settings = .defaults
            self.loadError = nil
            // Only a truly absent key qualifies; a value of another type is
            // left untouched rather than replaced by launch recovery.
            self.hasUnpersistedAutomaticLaserPointerShortcut =
                defaults.object(forKey: storageKey) == nil
                    && AppSettings.defaults.shortcuts.assignments[.laserPointer] != nil
            return
        }

        do {
            let loaded = try Self.decodeAndMigrate(data: data, decoder: decoder)
            self.settings = loaded.settings
            self.hasUnpersistedAutomaticLaserPointerShortcut = loaded.laserPointerShortcutMigration == .added
            self.loadError = nil
        } catch {
            self.settings = .defaults
            self.loadError = .settingsCorrupted(description: error.localizedDescription)
            AppLog.lifecycle.fault("Settings decoding failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func update<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>, to value: Value) throws {
        var candidate = settings
        candidate[keyPath: keyPath] = value
        try persist(candidate)
    }

    public func update(_ mutation: (inout AppSettings) -> Void) throws {
        var candidate = settings
        mutation(&candidate)
        try persist(candidate)
    }

    public func replace(with candidate: AppSettings) throws {
        try persist(candidate)
    }

    public func reset() throws {
        try persist(.defaults)
    }

    /// Persists the current settings without the automatically supplied Laser
    /// Pointer shortcut. Used only when the system rejects that combination
    /// at launch, so a new default can never block startup.
    public func releaseUnpersistedAutomaticLaserPointerShortcut() throws {
        precondition(
            hasUnpersistedAutomaticLaserPointerShortcut,
            "Only an automatically supplied Laser Pointer shortcut may be released."
        )
        var candidate = settings
        candidate.shortcuts.assignments[.laserPointer] = nil
        try persist(candidate)
    }

    private func persist(_ candidate: AppSettings) throws {
        do {
            var validated = candidate
            _ = try validated.shortcuts.validatingUniqueAssignments()
            validated.editor = try validated.editor.validatedColorPalette()
            let data = try encoder.encode(validated)
            defaults.set(data, forKey: storageKey)
            settings = validated
            loadError = nil
            hasUnpersistedAutomaticLaserPointerShortcut = false
        } catch let error as ScreenshotAppError {
            throw error
        } catch {
            let wrapped = ScreenshotAppError.settingsPersistenceFailed(description: error.localizedDescription)
            AppLog.lifecycle.error("Settings encoding failed: \(error.localizedDescription, privacy: .public)")
            throw wrapped
        }
    }

    enum LaserPointerShortcutMigration: String {
        case added
        case preservedExisting = "preserved-existing"
        case skippedConflict = "skipped-conflict"
    }

    /// Adds the default laser-pointer shortcut to a pre-14 document unless the
    /// action already has a binding or another global action uses `⌃⌥L`.
    static func migrateLaserPointerShortcut(
        in shortcuts: inout ShortcutSettings
    ) -> LaserPointerShortcutMigration {
        guard shortcuts.assignments[.laserPointer] == nil else { return .preservedExisting }
        let candidate = ShortcutSettings.defaultLaserPointerShortcut
        guard !shortcuts.assignments.values.contains(candidate) else { return .skippedConflict }
        shortcuts.assignments[.laserPointer] = candidate
        return .added
    }

    private static func decodeAndMigrate(
        data: Data,
        decoder: JSONDecoder
    ) throws -> (settings: AppSettings, laserPointerShortcutMigration: LaserPointerShortcutMigration?) {
        let decoded = try decoder.decode(AppSettings.self, from: data)
        guard decoded.schemaVersion <= AppSettings.currentSchemaVersion else {
            throw ScreenshotAppError.settingsCorrupted(
                description: "Unsupported schema version \(decoded.schemaVersion)."
            )
        }

        var migrated: AppSettings
        var laserPointerShortcutMigration: LaserPointerShortcutMigration?
        switch decoded.schemaVersion {
        case AppSettings.currentSchemaVersion:
            migrated = decoded
        case 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13:
            var upgraded = decoded
            if decoded.schemaVersion <= 8 {
                let legacyDefaults = [
                    upgraded.editor.defaultColorHex,
                    upgraded.editor.defaultTextColorHex,
                    upgraded.editor.defaultRectangleColorHex,
                    upgraded.editor.defaultEllipseColorHex
                ]
                for value in legacyDefaults {
                    if let legacyDefault = AnnotationColorPalette.normalizedHex(value),
                       !upgraded.editor.toolbarColorHexes.contains(legacyDefault) {
                        upgraded.editor.toolbarColorHexes.append(legacyDefault)
                    }
                }
            }
            // Schema 10 added Capture region corner-radius (decodeIfPresent).
            // Schema 11 adds Advanced.language (default Simplified Chinese) and
            // adopts 12 px as the factory region radius (was briefly 12 pt).
            // Schema 12 enables frozen color picking when the older document
            // omits its freeze preference; current documents require that key.
            // Schema 13 persists the default arrow style. Older documents
            // without the key retain the published filled-arrow default.
            // Schema 14 adds laser-pointer defaults (decoded as factory
            // defaults when absent) and its global shortcut, which is added
            // only when the user has not already claimed that combination.
            if decoded.schemaVersion <= 10,
               upgraded.capture.regionCornerRadius == 12,
               upgraded.capture.regionCornerRadiusUnit == .points
            {
                upgraded.capture.regionCornerRadiusUnit = .pixels
            }
            let laserShortcutMigration = Self.migrateLaserPointerShortcut(in: &upgraded.shortcuts)
            laserPointerShortcutMigration = laserShortcutMigration
            AppLog.lifecycle.notice(
                "Migrated settings schema: from=\(decoded.schemaVersion, privacy: .public), to=\(AppSettings.currentSchemaVersion, privacy: .public), toolbarColorCount=\(upgraded.editor.toolbarColorHexes.count, privacy: .public), regionCornerRadius=\(upgraded.capture.regionCornerRadius, privacy: .public), regionCornerRadiusUnit=\(upgraded.capture.regionCornerRadiusUnit.rawValue, privacy: .public), language=\(upgraded.advanced.language.rawValue, privacy: .public), colorPickerFreezesScreen=\(upgraded.colorPicker.freezesScreen, privacy: .public), defaultArrowStyle=\(upgraded.editor.defaultArrowHeadStyle.rawValue, privacy: .public), laserPointerShortcut=\(laserShortcutMigration.rawValue, privacy: .public)"
            )
            upgraded.schemaVersion = AppSettings.currentSchemaVersion
            migrated = upgraded
        default:
            throw ScreenshotAppError.settingsCorrupted(
                description: "No migration exists for schema version \(decoded.schemaVersion)."
            )
        }
        _ = try migrated.shortcuts.validatingUniqueAssignments()
        migrated.editor = try migrated.editor.validatedColorPalette()
        return (migrated, laserPointerShortcutMigration)
    }
}
