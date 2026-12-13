import Foundation
import Testing
import Core
@testable import SettingsStore

@Suite("WorkspaceLayout")
struct WorkspaceLayoutTests {
    @Test func defaultLayoutMatchesSpecification() {
        let layout = WorkspaceLayout()
        #expect(layout.showCode && layout.showPreview && layout.showBottomPanel)
        // Le code occupe moins de la moitié du centre : l'aperçu est le plus grand panneau.
        #expect(layout.codeFraction < 0.5)
    }

    @Test func presetsSetExpectedVisibility() {
        let base = WorkspaceLayout()
        let codeOnly = base.applying(.codeOnly)
        #expect(codeOnly.showCode && !codeOnly.showPreview)

        let fullscreen = base.applying(.previewFullscreen)
        #expect(!fullscreen.showCode && fullscreen.showPreview)
        #expect(!fullscreen.showSidebar && !fullscreen.showAIPanel && !fullscreen.showBottomPanel)

        let lesson = base.applying(.lesson)
        #expect(lesson.showCode && lesson.showPreview && lesson.showAIPanel)
        #expect(lesson.aiPanelWidth >= 380)
    }

    @Test func presetKeepsCustomSizes() {
        var base = WorkspaceLayout()
        base.bottomPanelHeight = 333
        #expect(base.applying(.codeOnly).bottomPanelHeight == 333)
    }

    @Test func normalizationNeverHidesBothCodeAndPreview() {
        var layout = WorkspaceLayout()
        layout.showCode = false
        layout.showPreview = false
        #expect(layout.normalized().showCode)
    }

    @Test func normalizationClampsSizes() {
        var layout = WorkspaceLayout()
        layout.codeFraction = 0.99
        layout.bottomPanelHeight = 1
        let normalized = layout.normalized()
        #expect(normalized.codeFraction == LayoutLimits.codeFraction.upperBound)
        #expect(normalized.bottomPanelHeight == LayoutLimits.bottomPanelHeight.lowerBound)
    }

    @Test func tolerantDecoding() throws {
        let json = Data(#"{"showPreview": false, "bottomTab": "inconnu", "codeFraction": "large"}"#.utf8)
        let layout = try JSONDecoder().decode(WorkspaceLayout.self, from: json)
        #expect(!layout.showPreview)
        #expect(layout.bottomTab == .output)
        #expect(layout.codeFraction == WorkspaceLayout().codeFraction)
    }
}

@MainActor
@Suite("LayoutStore")
struct LayoutStoreTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "BetterCodingTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func layoutsAreRememberedPerProject() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }

        let store = LayoutStore(defaults: defaults, projectID: "/projets/a")
        store.layout.codeFraction = 0.7
        store.switchProject(to: "/projets/b")
        #expect(store.layout.codeFraction == WorkspaceLayout().codeFraction)
        store.layout.showPreview = false

        store.switchProject(to: "/projets/a")
        #expect(store.layout.codeFraction == 0.7)

        let reloaded = LayoutStore(defaults: defaults, projectID: "/projets/b")
        #expect(reloaded.layout.showPreview == false)
    }

    @Test func applyingPresetPersists() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = LayoutStore(defaults: defaults)
        store.apply(.previewFullscreen)
        #expect(LayoutStore(defaults: defaults).layout.showCode == false)
    }

    @Test func focusModeShowsOnlyCodeAndRestores() {
        let (defaults, name) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = LayoutStore(defaults: defaults)
        store.layout.sidebarWidth = 260
        store.toggleFocusMode()
        #expect(store.isFocusMode)
        #expect(store.layout.showCode && !store.layout.showSidebar && !store.layout.showPreview)
        #expect(!store.layout.showAIPanel && !store.layout.showBottomPanel)
        // La disposition enregistrée reste celle d'avant le focus.
        #expect(LayoutStore(defaults: defaults).layout.showSidebar)

        store.toggleFocusMode()
        #expect(!store.isFocusMode)
        #expect(store.layout.showSidebar && store.layout.showPreview && store.layout.sidebarWidth == 260)
    }
}
