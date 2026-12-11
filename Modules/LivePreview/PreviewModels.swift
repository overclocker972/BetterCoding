public import Foundation

/// Document affiché dans l'aperçu.
public struct PreviewDocument: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Page web écrite par l'utilisateur (HTML/CSS/JS).
        case web
        /// Rapport enrichi produit par un script (Python…).
        case report
        /// Page servie par le serveur de développement embarqué (dossier du projet).
        case url
    }

    public var kind: Kind
    public var html: String
    /// URL à charger quand `kind == .url` (serveur de développement).
    public var url: URL?
    public var scriptSignature: String
    /// URL de base pour résoudre les chemins relatifs (images, CSS…).
    public var baseURL: URL?
    /// Incrémenté à chaque nouveau rendu.
    public var revision: Int

    public init(kind: Kind, html: String = "", url: URL? = nil, scriptSignature: String = "", baseURL: URL? = nil, revision: Int = 0) {
        self.kind = kind
        self.html = html
        self.url = url
        self.scriptSignature = scriptSignature
        self.baseURL = baseURL
        self.revision = revision
    }
}

/// Taille d'écran simulée par l'aperçu.
public enum PreviewDevice: String, CaseIterable, Identifiable, Sendable {
    case responsive, desktop, tablet, mobile, custom

    public var id: Self { self }

    /// Taille en points CSS (portrait), `nil` = remplit le panneau.
    public var size: CGSize? {
        switch self {
        case .responsive, .custom: nil
        case .desktop: CGSize(width: 1440, height: 900)
        case .tablet: CGSize(width: 820, height: 1180)
        case .mobile: CGSize(width: 393, height: 852)
        }
    }

    public var systemImage: String {
        switch self {
        case .responsive: "arrow.up.left.and.arrow.down.right"
        case .desktop: "desktopcomputer"
        case .tablet: "ipad"
        case .mobile: "iphone"
        case .custom: "ruler"
        }
    }
}

/// Ligne de la console de l'aperçu (console.log, erreurs JS…).
public struct PreviewConsoleEntry: Identifiable, Sendable, Equatable {
    public enum Level: String, Sendable { case log, info, warn, error, debug }
    public let id = UUID()
    public var level: Level
    public var text: String
    public var line: Int?
    public var date = Date()

    public init(level: Level, text: String, line: Int? = nil) {
        self.level = level
        self.text = text
        self.line = line
    }
}

/// Demande de surlignage d'une ligne (code → aperçu). `id` change à chaque demande.
public struct LineHighlightRequest: Equatable, Sendable {
    public var line: Int
    public var id = UUID()

    public init(line: Int) {
        self.line = line
    }
}

/// Calcule la taille du `WKWebView` et son zoom pour simuler un appareil.
///
/// Le cadre est réduit si l'appareil ne tient pas dans le panneau, et `pageZoom`
/// est réglé pour que la page voie toujours la largeur CSS de l'appareil
/// (rendu net, sans mise à l'échelle d'image).
public struct PreviewViewport: Equatable, Sendable {
    public var frame: CGSize
    public var pageZoom: Double

    public static func fit(device: CGSize?, landscape: Bool, zoom: Double, in available: CGSize) -> PreviewViewport {
        guard var size = device else {
            return PreviewViewport(frame: available, pageZoom: zoom)
        }
        if landscape { size = CGSize(width: size.height, height: size.width) }
        let fitScale = min(1, available.width / size.width, available.height / size.height)
        let scale = max(0.1, fitScale * zoom)
        return PreviewViewport(
            frame: CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()),
            pageZoom: scale
        )
    }
}
