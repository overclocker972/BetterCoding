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

    @Test func aiProviderDefaultsToAppleAndPersists() throws {
        let old = try JSONDecoder().decode(SettingsValues.self, from: Data(#"{"glassEnabled": true}"#.utf8))
        #expect(old.aiProviderID == "apple-intelligence")
        var values = SettingsValues()
        values.aiProviderID = "llama:modele.gguf"
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: JSONEncoder().encode(values))
        #expect(decoded.aiProviderID == "llama:modele.gguf")
    }

    @Test func aiServersPersistWithoutKey() throws {
        let old = try JSONDecoder().decode(SettingsValues.self, from: Data(#"{"glassEnabled": true}"#.utf8))
        #expect(old.aiServers.isEmpty)
        var values = SettingsValues()
        values.aiServers = [AIServer(id: "s1", name: "Ollama", model: "qwen2.5-coder", contextSize: 32768)]
        let data = try JSONEncoder().encode(values)
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: data)
        #expect(decoded.aiServers == values.aiServers)
        #expect(!String(decoding: data, as: UTF8.self).lowercased().contains("apikey"))
    }

    @Test func aiModelSettingsDefaultAndPersist() throws {
        let old = try JSONDecoder().decode(SettingsValues.self, from: Data(#"{"glassEnabled": true}"#.utf8))
        #expect(old.aiCreativity == .automatic)
        #expect(old.aiContextSize == 0)
        #expect(old.aiCustomInstructions.isEmpty)
        #expect(old.aiUseProviderIDs.isEmpty)
        #expect(AICreativity.automatic.temperature == nil)
        #expect(AICreativity.precise.temperature == 0.1)

        var values = SettingsValues()
        values.aiCreativity = .creative
        values.aiContextSize = 8192
        values.aiCustomInstructions = "Réponds en anglais."
        values.aiUseProviderIDs = ["completion": "llama:petit.gguf"]
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: JSONEncoder().encode(values))
        #expect(decoded == values)
    }

    @Test func musicSettingsDefaultAndPersist() throws {
        let old = try JSONDecoder().decode(SettingsValues.self, from: Data(#"{"glassEnabled": true}"#.utf8))
        #expect(old.musicEnabled)
        #expect(old.musicSource == "auto")
        #expect(old.musicShowInToolbar)
        #expect(old.musicShowArtwork)

        var values = SettingsValues()
        values.musicEnabled = false
        values.musicSource = "spotify"
        values.musicShowInToolbar = false
        values.musicShowArtwork = false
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

    @Test func aiSettingsDefaultOnAndFollowMasterSwitch() throws {
        let old = try JSONDecoder().decode(SettingsValues.self, from: Data(#"{"glassEnabled": true}"#.utf8))
        #expect(old.aiEnabled && old.aiEditorMenuActive && old.aiErrorHelpActive)
        #expect(old.aiInlineCompletionActive && old.aiAutoOpenPanelActive && old.aiReadsProjectFiles)

        var values = SettingsValues()
        values.aiErrorHelpEnabled = false
        #expect(values.aiEditorMenuActive && !values.aiErrorHelpActive)
        values.aiEnabled = false
        #expect(!values.aiEditorMenuActive && !values.aiInlineCompletionActive && !values.aiAutoOpenPanelActive)
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: JSONEncoder().encode(values))
        #expect(decoded.aiEnabled == false && decoded.aiErrorHelpEnabled == false && decoded.aiEditorMenuEnabled)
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

@Suite("Réglages d'apparence")
struct AppearanceSettingsTests {
    @Test func oldSettingsWithoutAppearanceKeysGetDefaults() throws {
        let json = Data(#"{"glassEnabled": false, "hasCompletedOnboarding": true}"#.utf8)
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: json)
        #expect(decoded.glassEnabled == false)
        #expect(decoded.wallpaperKind == .gradient)
        #expect(decoded.gradientPreset == .nebula)
        #expect(decoded.veilTint == .automatic)
        #expect(decoded.energySaver == .automatic)
        #expect(decoded.preferredLanguage == .python)
        #expect(decoded.experienceLevel == .beginner)
    }

    @Test func unknownAppearanceValuesFallBackToDefaults() throws {
        let json = Data(#"""
        {"wallpaperKind": "hologram", "gradientPreset": 3, "veilTint": "plaid",
         "energySaver": "turbo", "wallpaperImagePath": "/tmp/a.png", "veilOpacity": "beaucoup"}
        """#.utf8)
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: json)
        #expect(decoded.wallpaperKind == .gradient)
        #expect(decoded.gradientPreset == .nebula)
        #expect(decoded.veilTint == .automatic)
        #expect(decoded.energySaver == .automatic)
        #expect(decoded.wallpaperImagePath == "/tmp/a.png")
        #expect(decoded.veilOpacity == 0.22)
    }

    @Test func normalizationClampsAppearanceValues() {
        var values = SettingsValues()
        values.veilOpacity = 2
        values.wallpaperBlur = -5
        values.recentWallpapers = [""] + (0..<20).map { "/tmp/\($0).png" }
        let normalized = values.normalized()
        #expect(normalized.veilOpacity == AppearanceLimits.veilOpacity.upperBound)
        #expect(normalized.wallpaperBlur == 0)
        #expect(normalized.recentWallpapers.count == AppearanceLimits.recentWallpapers)
        #expect(normalized.recentWallpapers.first == "/tmp/0.png")
    }

    @Test func gradientPresetsAreThreeByThree() {
        for preset in GradientPreset.allCases {
            #expect(preset.colors.count == 9)
        }
    }

    @Test func appearanceRoundTrips() throws {
        var values = SettingsValues()
        values.wallpaperKind = .video
        values.wallpaperVideoPath = "/tmp/loop.mov"
        values.veilTint = .indigo
        values.energySaver = .never
        values.experienceLevel = .advanced
        let data = try JSONEncoder().encode(values)
        #expect(try JSONDecoder().decode(SettingsValues.self, from: data) == values)
    }

    @Test func choosingAFileUpdatesRecents() {
        var values = SettingsValues()
        values.useWallpaperFile("/a.jpg", kind: .image)
        values.useWallpaperFile("/b.mov", kind: .video)
        values.useWallpaperFile("/a.jpg", kind: .image)
        #expect(values.wallpaperKind == .image)
        #expect(values.wallpaperImagePath == "/a.jpg")
        #expect(values.wallpaperVideoPath == "/b.mov")
        #expect(values.recentWallpapers == ["/a.jpg", "/b.mov"])

        for index in 0..<20 { values.useWallpaperFile("/\(index).png", kind: .image) }
        #expect(values.recentWallpapers.count == AppearanceLimits.recentWallpapers)
        #expect(values.recentWallpapers.first == "/19.png")
    }

    @Test func forgettingTheCurrentFileFallsBackToGradient() {
        var values = SettingsValues()
        values.useWallpaperFile("/b.mov", kind: .video)
        values.forgetWallpaperFile("/b.mov")
        #expect(values.wallpaperKind == .gradient)
        #expect(values.recentWallpapers.isEmpty)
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

@Suite("Copie des fonds d'écran")
struct WallpaperLibraryTests {
    private func makeTemp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "bc-wall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func importedFileSurvivesWhenOriginalIsDeleted() throws {
        let root = try makeTemp()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = WallpaperLibrary(directory: root.appending(path: "Wallpapers"))
        let original = root.appending(path: "plage.jpg")
        try Data("photo".utf8).write(to: original)

        let copy = try library.importFile(at: original)
        #expect(copy != original.path)
        #expect(library.contains(copy))
        #expect(URL(fileURLWithPath: copy).lastPathComponent == "plage.jpg")

        try FileManager.default.removeItem(at: original)
        #expect(try Data(contentsOf: URL(fileURLWithPath: copy)) == Data("photo".utf8))
    }

    @Test func sameFileIsNotCopiedTwiceButSameNameIsKeptApart() throws {
        let root = try makeTemp()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = WallpaperLibrary(directory: root.appending(path: "Wallpapers"))
        let first = root.appending(path: "a/fond.mov")
        let other = root.appending(path: "b/fond.mov")
        for (url, text) in [(first, "un"), (other, "deux")] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }

        let copyA = try library.importFile(at: first)
        #expect(try library.importFile(at: first) == copyA)
        #expect(try library.importFile(at: URL(fileURLWithPath: copyA)) == copyA)
        let copyB = try library.importFile(at: other)
        #expect(copyB != copyA)
        #expect(URL(fileURLWithPath: copyB).lastPathComponent == "fond 2.mov")
    }

    @Test func pruneRemovesOnlyUnusedCopies() throws {
        let root = try makeTemp()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = WallpaperLibrary(directory: root.appending(path: "Wallpapers"))
        let outside = root.appending(path: "dehors.png")
        try Data("x".utf8).write(to: outside)
        var paths: [String] = []
        for name in ["1.png", "2.png"] {
            let url = root.appending(path: name)
            try Data(name.utf8).write(to: url)
            paths.append(try library.importFile(at: url))
        }

        var values = SettingsValues()
        values.useWallpaperFile(paths[0], kind: .image)
        values.useWallpaperFile(paths[1], kind: .image)
        values.useWallpaperFile(outside.path, kind: .image)
        values.forgetWallpaperFile(paths[0])

        let removed = library.prune(keeping: values.wallpaperFilesInUse)
        #expect(removed.count == 1)
        #expect(!FileManager.default.fileExists(atPath: paths[0]))
        #expect(FileManager.default.fileExists(atPath: paths[1]))
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }
}
