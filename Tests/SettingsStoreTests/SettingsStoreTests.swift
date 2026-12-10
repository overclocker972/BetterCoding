import Foundation
import Testing
import Core
@testable import SettingsStore

/// Fournit une suite UserDefaults jetable, isolée des réglages réels.
private func makeIsolatedDefaults() -> (UserDefaults, String) {
    let name = "BetterCodingTests.\(UUID().uuidString)"
    return (UserDefaults(suiteName: name)!, name)
}

@Suite("SettingsValues")
struct SettingsValuesTests {
    @Test func defaultsMatchSpecification() {
        let values = SettingsValues()
        #expect(values.liveModeEnabled, "Le mode Live est activé par défaut")
        #expect(values.liveDebounceMilliseconds == 300)
        #expect(values.glassEnabled)
        #expect(values.interfaceLanguage == .system)
        #expect(!values.hasCompletedOnboarding)
    }

    @Test func roundTripsThroughJSON() throws {
        var values = SettingsValues()
        values.glassEnabled = false
        values.interfaceLanguage = .english
        values.editorFontSize = 16
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: JSONEncoder().encode(values))
        #expect(decoded == values)
    }

    @Test func missingKeysFallBackToDefaults() throws {
        let json = Data(#"{"glassEnabled": false}"#.utf8)
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: json)
        #expect(decoded.glassEnabled == false)
        #expect(decoded.liveDebounceMilliseconds == 300)
        #expect(decoded.livePreviewEnabled)
    }

    @Test func wrongTypesAndUnknownValuesFallBackToDefaults() throws {
        let json = Data(#"""
        {"liveDebounceMilliseconds": "vite", "interfaceLanguage": "klingon",
         "futureSetting": 42, "safeModeEnabled": false}
        """#.utf8)
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: json)
        #expect(decoded.liveDebounceMilliseconds == 300)
        #expect(decoded.interfaceLanguage == .system)
        #expect(decoded.safeModeEnabled == false)
    }

    @Test func normalizationClampsOutOfRangeValues() {
        var values = SettingsValues()
        values.liveDebounceMilliseconds = 5
        values.liveTimeoutSeconds = 500
        let normalized = values.normalized()
        #expect(normalized.liveDebounceMilliseconds == LayoutLimits.liveDebounceMilliseconds.lowerBound)
        #expect(normalized.liveTimeoutSeconds == LayoutLimits.liveTimeoutSeconds.upperBound)
    }
}

@MainActor
@Suite("AppSettings")
struct AppSettingsTests {
    @Test func persistsChangesAndReloadsThem() {
        let (defaults, name) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = AppSettings(defaults: defaults)
        settings.values.liveModeEnabled = false
        settings.values.liveTimeoutSeconds = 12

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.values.liveModeEnabled == false)
        #expect(reloaded.values.liveTimeoutSeconds == 12)
    }

    @Test func corruptedStorageFallsBackToDefaults() {
        let (defaults, name) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("pas du json".utf8), forKey: AppSettings.storageKey)

        #expect(AppSettings(defaults: defaults).values == SettingsValues())
    }

    @Test func resetRestoresDefaults() {
        let (defaults, name) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.values.glassEnabled = false
        settings.resetToDefaults()
        #expect(settings.values == SettingsValues())
        #expect(AppSettings(defaults: defaults).values == SettingsValues())
    }

    @Test func languageChangeWritesAppleLanguages() {
        let (defaults, name) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)

        settings.values.interfaceLanguage = .english
        #expect(defaults.stringArray(forKey: "AppleLanguages") == ["en"])

        settings.values.interfaceLanguage = .system
        #expect(defaults.persistentDomain(forName: name)?["AppleLanguages"] == nil)
    }
}
