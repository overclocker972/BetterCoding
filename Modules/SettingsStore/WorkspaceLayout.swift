import Core

/// Onglets du panneau du bas.
public enum BottomTab: String, Codable, CaseIterable, Sendable {
    case terminal, output, problems, previewConsole, debug, tests, variables
}

/// Préréglages de disposition accessibles en un clic.
public enum LayoutPreset: String, Codable, CaseIterable, Sendable {
    case codeAndPreview, codeOnly, previewFullscreen, lesson
}

/// Disposition de la fenêtre de travail, mémorisée **par projet**.
///
/// Les largeurs latérales sont en points ; le partage code/aperçu est une fraction
/// de la zone centrale, pour rester proportionnel quand la fenêtre change de taille.
public struct WorkspaceLayout: Codable, Equatable, Sendable {
    public var showSidebar = true
    public var showCode = true
    public var showPreview = true
    public var showAIPanel = true
    public var showBottomPanel = true

    public var sidebarWidth: Double = 200
    public var aiPanelWidth: Double = 340
    public var bottomPanelHeight: Double = 210
    /// Part de la zone centrale occupée par le code (le reste va à l'aperçu).
    /// 0,45 ≈ code 37 % / aperçu 46 % de la fenêtre avec la barre latérale ouverte.
    public var codeFraction: Double = 0.45
    public var bottomTab = BottomTab.output

    public init() {}

    /// Applique un préréglage en conservant les tailles personnalisées non concernées.
    public func applying(_ preset: LayoutPreset) -> WorkspaceLayout {
        var layout = self
        switch preset {
        case .codeAndPreview:
            layout.showSidebar = true
            layout.showCode = true
            layout.showPreview = true
            layout.showBottomPanel = true
            layout.codeFraction = WorkspaceLayout().codeFraction
        case .codeOnly:
            layout.showSidebar = true
            layout.showCode = true
            layout.showPreview = false
            layout.showBottomPanel = true
        case .previewFullscreen:
            layout.showSidebar = false
            layout.showCode = false
            layout.showPreview = true
            layout.showAIPanel = false
            layout.showBottomPanel = false
        case .lesson:
            layout.showSidebar = false
            layout.showCode = true
            layout.showPreview = true
            layout.showAIPanel = true
            layout.showBottomPanel = true
            layout.codeFraction = 0.5
            layout.aiPanelWidth = max(layout.aiPanelWidth, 380)
        }
        return layout.normalized()
    }

    /// Copie dont les tailles sont ramenées dans leurs bornes.
    /// Garantit aussi qu'au moins le code ou l'aperçu reste visible.
    public func normalized() -> WorkspaceLayout {
        var copy = self
        copy.sidebarWidth = sidebarWidth.clamped(to: LayoutLimits.sidebarWidth)
        copy.aiPanelWidth = aiPanelWidth.clamped(to: LayoutLimits.aiPanelWidth)
        copy.bottomPanelHeight = bottomPanelHeight.clamped(to: LayoutLimits.bottomPanelHeight)
        copy.codeFraction = codeFraction.clamped(to: LayoutLimits.codeFraction)
        if !copy.showCode && !copy.showPreview { copy.showCode = true }
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case showSidebar, showCode, showPreview, showAIPanel, showBottomPanel
        case sidebarWidth, aiPanelWidth, bottomPanelHeight, codeFraction, bottomTab
    }

    /// Décodage tolérant : une clé absente ou invalide reprend sa valeur par défaut.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = WorkspaceLayout()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? container.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        showSidebar = value(.showSidebar, defaults.showSidebar)
        showCode = value(.showCode, defaults.showCode)
        showPreview = value(.showPreview, defaults.showPreview)
        showAIPanel = value(.showAIPanel, defaults.showAIPanel)
        showBottomPanel = value(.showBottomPanel, defaults.showBottomPanel)
        sidebarWidth = value(.sidebarWidth, defaults.sidebarWidth)
        aiPanelWidth = value(.aiPanelWidth, defaults.aiPanelWidth)
        bottomPanelHeight = value(.bottomPanelHeight, defaults.bottomPanelHeight)
        codeFraction = value(.codeFraction, defaults.codeFraction)
        bottomTab = value(.bottomTab, defaults.bottomTab)
    }
}
