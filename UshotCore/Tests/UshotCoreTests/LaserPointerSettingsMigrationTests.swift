import Foundation
import Testing
@testable import UshotCore

/// Rejects one action at registration time, like Carbon's exclusive
/// registration when another application already owns the combination.
@MainActor
private final class RejectingHotKeyManager: GlobalHotKeyManaging {
    var onAction: ((HotKeyAction) -> Void)?
    private(set) var assignments: [HotKeyAction: HotKeyShortcut] = [:]
    private(set) var registerCallCount = 0
    let rejectedAction: HotKeyAction?

    init(rejecting action: HotKeyAction?) {
        rejectedAction = action
    }

    func register(_ assignments: [HotKeyAction: HotKeyShortcut]) throws {
        registerCallCount += 1
        if let rejectedAction, assignments[rejectedAction] != nil {
            throw ScreenshotAppError.shortcutConflict(action: rejectedAction, status: -9878)
        }
        self.assignments = assignments
    }

    func update(action: HotKeyAction, to shortcut: HotKeyShortcut) throws {
        var candidate = assignments
        candidate[action] = shortcut
        try register(candidate)
    }

    func unregisterAll() throws {
        assignments.removeAll()
    }
}

@MainActor
struct LaserPointerSettingsMigrationTests {
    private typealias Fixture = (defaults: UserDefaults, key: String, suite: String)

    private func makeDefaults() throws -> Fixture {
        let suite = "UshotCoreTests.LaserPointer.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, "settings", suite)
    }

    /// Encodes a pre-14 document: no `laserPointer` object and no
    /// `.laserPointer` global shortcut.
    private func legacyData(
        schema: Int,
        customize: (inout AppSettings) -> Void = { _ in }
    ) throws -> Data {
        var legacy = AppSettings.defaults
        legacy.schemaVersion = schema
        legacy.shortcuts.assignments[.laserPointer] = nil
        customize(&legacy)
        return try settingsData(legacy) { object in
            object.removeValue(forKey: "laserPointer")
        }
    }

    private func settingsData(
        _ settings: AppSettings,
        edit: (inout [String: Any]) -> Void
    ) throws -> Data {
        let encoded = try JSONEncoder().encode(settings)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    @Test
    func factoryDefaultsIncludeLaserPointerShortcutAndSettings() throws {
        let defaults = AppSettings.defaults
        #expect(AppSettings.currentSchemaVersion == 14)
        #expect(defaults.laserPointer == LaserPointerSettings())
        let shortcut = try #require(defaults.shortcuts.assignments[.laserPointer])
        #expect(shortcut == HotKeyShortcut(keyCode: 37, modifiers: [.control, .option]))
        #expect(shortcut.displayString == "⌃⌥L")
        _ = try defaults.shortcuts.validatingUniqueAssignments()
        #expect(HotKeyAction.laserPointer.rawValue == 8)
    }

    @Test(arguments: Array(1...13))
    func legacyDocumentsReceiveLaserDefaultsAndShortcut(schema: Int) throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let data = try legacyData(schema: schema) { legacy in
            legacy.capture.automaticallyCopies = true
            legacy.advanced.language = .english
        }
        fixture.defaults.set(data, forKey: fixture.key)

        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.loadError == nil)
        #expect(store.settings.schemaVersion == 14)
        #expect(store.settings.laserPointer == LaserPointerSettings())
        #expect(store.settings.shortcuts.assignments[.laserPointer] == ShortcutSettings.defaultLaserPointerShortcut)
        #expect(store.settings.capture.automaticallyCopies)
        #expect(store.settings.advanced.language == .english)
        #expect(store.settings.shortcuts.assignments[.screenRuler] == ShortcutSettings.defaults.assignments[.screenRuler])
    }

    @Test
    func migrationNeverOverridesAnExistingUseOfControlOptionL() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let claimed = ShortcutSettings.defaultLaserPointerShortcut
        let data = try legacyData(schema: 13) { legacy in
            legacy.shortcuts.assignments[.captureRegion] = claimed
        }
        fixture.defaults.set(data, forKey: fixture.key)

        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.loadError == nil)
        #expect(store.settings.shortcuts.assignments[.captureRegion] == claimed)
        #expect(store.settings.shortcuts.assignments[.laserPointer] == nil)
        #expect(store.settings.laserPointer == LaserPointerSettings())

        // The unbound action survives persistence and a later reload.
        try store.update(\AppSettings.laserPointer.trailDuration, to: .long)
        let reloaded = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(reloaded.loadError == nil)
        #expect(reloaded.settings.schemaVersion == 14)
        #expect(reloaded.settings.shortcuts.assignments[.laserPointer] == nil)
        #expect(reloaded.settings.shortcuts.assignments[.captureRegion] == claimed)
        #expect(reloaded.settings.laserPointer.trailDuration == .long)
    }

    @Test
    func migrationHelperPreservesAnExistingLaserBinding() {
        var shortcuts = ShortcutSettings.defaults
        let custom = HotKeyShortcut(keyCode: 37, modifiers: [.command, .shift])
        shortcuts.assignments[.laserPointer] = custom
        #expect(SettingsStore.migrateLaserPointerShortcut(in: &shortcuts) == .preservedExisting)
        #expect(shortcuts.assignments[.laserPointer] == custom)

        shortcuts.assignments[.laserPointer] = nil
        #expect(SettingsStore.migrateLaserPointerShortcut(in: &shortcuts) == .added)
        #expect(shortcuts.assignments[.laserPointer] == ShortcutSettings.defaultLaserPointerShortcut)

        shortcuts.assignments[.laserPointer] = nil
        shortcuts.assignments[.colorPicker] = ShortcutSettings.defaultLaserPointerShortcut
        #expect(SettingsStore.migrateLaserPointerShortcut(in: &shortcuts) == .skippedConflict)
        #expect(shortcuts.assignments[.laserPointer] == nil)
    }

    @Test
    func legacyExplicitLaserObjectIsPreserved() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        var legacy = AppSettings.defaults
        legacy.schemaVersion = 13
        legacy.laserPointer = LaserPointerSettings(
            defaultColor: .green,
            thickness: .thick,
            trailDuration: .short,
            showsClickRipple: false
        )
        fixture.defaults.set(try JSONEncoder().encode(legacy), forKey: fixture.key)

        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.loadError == nil)
        #expect(store.settings.laserPointer == legacy.laserPointer)
    }

    @Test
    func laserSettingsPersistAcrossReload() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        let custom = LaserPointerSettings(
            defaultColor: .purple,
            thickness: .thin,
            trailDuration: .long,
            showsClickRipple: false
        )
        try store.update(\AppSettings.laserPointer, to: custom)

        let reloaded = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(reloaded.loadError == nil)
        #expect(reloaded.settings == store.settings)
        #expect(reloaded.settings.laserPointer == custom)
        let persisted = try #require(fixture.defaults.data(forKey: fixture.key))
        let object = try #require(JSONSerialization.jsonObject(with: persisted) as? [String: Any])
        let laser = try #require(object["laserPointer"] as? [String: Any])
        #expect(laser["defaultColor"] as? String == "purple")
        #expect(laser["thickness"] as? String == "thin")
        #expect(laser["trailDuration"] as? String == "long")
        #expect(laser["showsClickRipple"] as? Bool == false)
    }

    enum InvalidCurrentDocument: CaseIterable, Sendable {
        case missingObject, missingField, unknownColor, wrongType
    }

    @Test(arguments: InvalidCurrentDocument.allCases)
    func currentSchemaRequiresAValidLaserObject(value: InvalidCurrentDocument) throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let data = try settingsData(.defaults) { object in
            var laser = object["laserPointer"] as? [String: Any] ?? [:]
            switch value {
            case .missingObject:
                object.removeValue(forKey: "laserPointer")
                return
            case .missingField: laser.removeValue(forKey: "trailDuration")
            case .unknownColor: laser["defaultColor"] = "infrared"
            case .wrongType: laser["showsClickRipple"] = "yes"
            }
            object["laserPointer"] = laser
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(AppSettings.self, from: data)
        }
        fixture.defaults.set(data, forKey: fixture.key)
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.loadError != nil)
        #expect(store.settings == .defaults)
        #expect(fixture.defaults.data(forKey: fixture.key) == data)
    }

    @Test
    func futureSchemaFailsClosed() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        var future = AppSettings.defaults
        future.schemaVersion = 15
        let data = try JSONEncoder().encode(future)
        fixture.defaults.set(data, forKey: fixture.key)

        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.loadError != nil)
        #expect(store.settings == .defaults)
        #expect(fixture.defaults.data(forKey: fixture.key) == data)
    }

    // MARK: Launch registration

    @Test
    func systemConflictReleasesOnlyTheMigratedLaserShortcut() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        fixture.defaults.set(try legacyData(schema: 13), forKey: fixture.key)
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.hasUnpersistedAutomaticLaserPointerShortcut)
        let manager = RejectingHotKeyManager(rejecting: .laserPointer)

        let outcome = try LaunchHotKeyRegistration.register(using: manager, settingsStore: store)
        #expect(outcome == .releasedAutomaticLaserPointerShortcut)
        #expect(store.settings.shortcuts.assignments[.laserPointer] == nil)
        #expect(!store.hasUnpersistedAutomaticLaserPointerShortcut)
        #expect(manager.assignments == store.settings.shortcuts.assignments)
        #expect(manager.assignments[.captureRegion] == ShortcutSettings.defaults.assignments[.captureRegion])

        let reloaded = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(reloaded.loadError == nil)
        #expect(reloaded.settings.schemaVersion == 14)
        #expect(reloaded.settings.shortcuts.assignments[.laserPointer] == nil)
        #expect(!reloaded.hasUnpersistedAutomaticLaserPointerShortcut)
    }

    @Test
    func migratedLaserShortcutRegistersWhenFree() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let legacy = try legacyData(schema: 12)
        fixture.defaults.set(legacy, forKey: fixture.key)
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        let manager = RejectingHotKeyManager(rejecting: nil)

        #expect(try LaunchHotKeyRegistration.register(using: manager, settingsStore: store) == .registered)
        #expect(manager.assignments[.laserPointer] == ShortcutSettings.defaultLaserPointerShortcut)
        // Loading and registering never rewrite the stored document.
        #expect(fixture.defaults.data(forKey: fixture.key) == legacy)
    }

    @Test
    func systemConflictReleasesTheUnsavedFactoryLaserShortcut() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        // A user who never changed a setting has no stored document at all.
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.hasUnpersistedAutomaticLaserPointerShortcut)
        let manager = RejectingHotKeyManager(rejecting: .laserPointer)

        #expect(
            try LaunchHotKeyRegistration.register(using: manager, settingsStore: store)
                == .releasedAutomaticLaserPointerShortcut
        )
        #expect(manager.assignments[.laserPointer] == nil)
        #expect(manager.assignments.count == HotKeyAction.allCases.count - 1)
        let reloaded = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(reloaded.loadError == nil)
        #expect(reloaded.settings.shortcuts.assignments[.laserPointer] == nil)
        #expect(!reloaded.hasUnpersistedAutomaticLaserPointerShortcut)
    }

    @Test
    func corruptDocumentIsNeverOverwrittenByLaunchRecovery() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let corrupt = Data("not-json".utf8)
        fixture.defaults.set(corrupt, forKey: fixture.key)
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(store.loadError != nil)
        #expect(!store.hasUnpersistedAutomaticLaserPointerShortcut)
        let manager = RejectingHotKeyManager(rejecting: .laserPointer)

        #expect(throws: ScreenshotAppError.self) {
            try LaunchHotKeyRegistration.register(using: manager, settingsStore: store)
        }
        #expect(fixture.defaults.data(forKey: fixture.key) == corrupt)
    }

    @Test
    func nonDataSettingsValueIsNeverOverwrittenByLaunchRecovery() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        fixture.defaults.set(["unexpected": true], forKey: fixture.key)
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(!store.hasUnpersistedAutomaticLaserPointerShortcut)
        let manager = RejectingHotKeyManager(rejecting: .laserPointer)

        #expect(throws: ScreenshotAppError.self) {
            try LaunchHotKeyRegistration.register(using: manager, settingsStore: store)
        }
        let preserved = try #require(fixture.defaults.dictionary(forKey: fixture.key))
        #expect(preserved["unexpected"] as? Bool == true)
    }

    @Test
    func persistedLaserShortcutConflictStillFailsStrictly() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let initial = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        try initial.update(\AppSettings.capture.automaticallyCopies, to: true)
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        #expect(!store.hasUnpersistedAutomaticLaserPointerShortcut)
        let manager = RejectingHotKeyManager(rejecting: .laserPointer)

        #expect(throws: ScreenshotAppError.self) {
            try LaunchHotKeyRegistration.register(using: manager, settingsStore: store)
        }
        #expect(store.settings.shortcuts.assignments[.laserPointer] == ShortcutSettings.defaultLaserPointerShortcut)
    }

    @Test
    func otherActionConflictInMigratedDocumentStillFails() throws {
        let fixture = try makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        fixture.defaults.set(try legacyData(schema: 13), forKey: fixture.key)
        let store = SettingsStore(defaults: fixture.defaults, storageKey: fixture.key)
        let manager = RejectingHotKeyManager(rejecting: .captureWindow)

        #expect(throws: ScreenshotAppError.self) {
            try LaunchHotKeyRegistration.register(using: manager, settingsStore: store)
        }
        #expect(store.hasUnpersistedAutomaticLaserPointerShortcut)
        #expect(store.settings.shortcuts.assignments[.laserPointer] == ShortcutSettings.defaultLaserPointerShortcut)
    }
}
