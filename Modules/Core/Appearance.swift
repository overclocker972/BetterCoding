// Types d'apparence partagés entre les réglages (SettingsStore) et le rendu
// (DesignSystem). Aucune dépendance UI : les couleurs sont de simples triplets RVB.

/// Couleur sRGB simple (composantes entre 0 et 1).
public struct RGB: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// Nature du fond d'écran de la fenêtre.
public enum WallpaperKind: String, Codable, CaseIterable, Sendable {
    /// Dégradé animé intégré (galerie).
    case gradient
    /// Image choisie par l'utilisateur.
    case image
    /// Vidéo en boucle choisie par l'utilisateur.
    case video
}

/// Dégradés animés intégrés à l'app (aucun fichier à télécharger).
public enum GradientPreset: String, Codable, CaseIterable, Sendable {
    case nebula, ocean, aurora, sunset, forest, graphite

    /// Grille 3 × 3 de couleurs du dégradé maillé, ligne par ligne.
    public var colors: [RGB] {
        switch self {
        case .nebula:
            [RGB(0.06, 0.05, 0.18), RGB(0.20, 0.10, 0.42), RGB(0.05, 0.16, 0.32),
             RGB(0.32, 0.12, 0.48), RGB(0.10, 0.30, 0.52), RGB(0.04, 0.38, 0.44),
             RGB(0.08, 0.06, 0.22), RGB(0.18, 0.08, 0.36), RGB(0.03, 0.20, 0.30)]
        case .ocean:
            [RGB(0.01, 0.08, 0.20), RGB(0.02, 0.20, 0.40), RGB(0.00, 0.30, 0.45),
             RGB(0.03, 0.25, 0.50), RGB(0.05, 0.45, 0.62), RGB(0.02, 0.35, 0.50),
             RGB(0.01, 0.10, 0.25), RGB(0.02, 0.22, 0.38), RGB(0.00, 0.15, 0.28)]
        case .aurora:
            [RGB(0.02, 0.06, 0.12), RGB(0.05, 0.30, 0.28), RGB(0.10, 0.12, 0.30),
             RGB(0.08, 0.45, 0.35), RGB(0.20, 0.55, 0.45), RGB(0.30, 0.20, 0.50),
             RGB(0.02, 0.08, 0.14), RGB(0.05, 0.20, 0.22), RGB(0.12, 0.08, 0.25)]
        case .sunset:
            [RGB(0.20, 0.05, 0.15), RGB(0.45, 0.12, 0.25), RGB(0.30, 0.08, 0.30),
             RGB(0.70, 0.30, 0.20), RGB(0.85, 0.45, 0.30), RGB(0.55, 0.20, 0.35),
             RGB(0.25, 0.06, 0.18), RGB(0.40, 0.12, 0.22), RGB(0.18, 0.05, 0.20)]
        case .forest:
            [RGB(0.02, 0.10, 0.06), RGB(0.06, 0.22, 0.12), RGB(0.03, 0.16, 0.14),
             RGB(0.10, 0.30, 0.15), RGB(0.18, 0.42, 0.22), RGB(0.08, 0.30, 0.26),
             RGB(0.02, 0.10, 0.07), RGB(0.05, 0.18, 0.10), RGB(0.03, 0.12, 0.10)]
        case .graphite:
            [RGB(0.07, 0.07, 0.08), RGB(0.16, 0.16, 0.18), RGB(0.10, 0.10, 0.12),
             RGB(0.22, 0.22, 0.25), RGB(0.30, 0.30, 0.34), RGB(0.18, 0.18, 0.21),
             RGB(0.08, 0.08, 0.09), RGB(0.14, 0.14, 0.16), RGB(0.09, 0.09, 0.10)]
        }
    }
}

/// Teinte du voile posé sur le fond pour garder l'interface lisible.
public enum VeilTint: String, Codable, CaseIterable, Sendable {
    /// Noir en mode sombre, blanc en mode clair.
    case automatic
    case black, white, indigo, blue, green, warm

    /// Couleur fixe, ou `nil` pour `automatic` (dépend du mode clair/sombre).
    public var fixedColor: RGB? {
        switch self {
        case .automatic: nil
        case .black: RGB(0, 0, 0)
        case .white: RGB(1, 1, 1)
        case .indigo: RGB(0.16, 0.12, 0.40)
        case .blue: RGB(0.05, 0.20, 0.45)
        case .green: RGB(0.04, 0.28, 0.18)
        case .warm: RGB(0.40, 0.18, 0.08)
        }
    }
}

/// Mode économie : quand mettre les fonds animés et vidéo en pause.
public enum EnergySaverMode: String, Codable, CaseIterable, Sendable {
    /// En pause sur batterie, en mode Économie d'énergie ou quand le Mac chauffe.
    case automatic
    /// Toujours en pause (fond figé).
    case always
    /// Jamais en pause (sauf fenêtre inactive et « Réduire les animations »).
    case never
}

/// Bornes des réglages d'apparence.
public enum AppearanceLimits {
    /// Opacité du voile.
    public static let veilOpacity: ClosedRange<Double> = 0...0.85
    /// Flou appliqué au fond image/vidéo (points).
    public static let wallpaperBlur: ClosedRange<Double> = 0...40
    /// Nombre de fichiers récents gardés dans la galerie.
    public static let recentWallpapers = 8
}
