public import SwiftUI
public import Core

extension RGB {
    /// Couleur SwiftUI correspondante (espace sRGB).
    public var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

/// Dégradé maillé animé d'un préréglage de la galerie.
///
/// `paused` fige l'animation (fenêtre inactive, « Réduire les animations »,
/// mode économie, vignette de galerie…). Figé, le dégradé ne coûte rien :
/// `TimelineView` ne redessine plus.
public struct GradientWallpaper: View {
    public var preset: GradientPreset
    public var paused: Bool

    public init(preset: GradientPreset, paused: Bool = false) {
        self.preset = preset
        self.paused = paused
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { context in
            let t = paused ? 0 : Float(context.date.timeIntervalSinceReferenceDate)
            MeshGradient(width: 3, height: 3, points: Self.points(at: t), colors: preset.colors.map(\.color))
        }
    }

    /// Les coins restent fixes ; les points intérieurs et des bords oscillent lentement.
    private static func points(at t: Float) -> [SIMD2<Float>] {
        let a = 0.5 + 0.18 * sin(t * 0.21)
        let b = 0.5 + 0.18 * cos(t * 0.17)
        return [
            [0, 0], [a, 0], [1, 0],
            [0, b], [0.5 + 0.15 * sin(t * 0.13), 0.5 + 0.15 * cos(t * 0.19)], [1, 1 - b],
            [0, 1], [1 - a, 1], [1, 1],
        ]
    }
}

/// Voile teinté posé sur le fond pour garder l'interface lisible.
///
/// Teinte `automatic` : noir en mode sombre, blanc en mode clair.
public struct Veil: View {
    public var tint: VeilTint
    public var opacity: Double
    @Environment(\.colorScheme) private var colorScheme

    public init(tint: VeilTint = .automatic, opacity: Double = 0.22) {
        self.tint = tint
        self.opacity = opacity
    }

    public var body: some View {
        resolvedColor.opacity(opacity.clamped(to: AppearanceLimits.veilOpacity))
            .allowsHitTesting(false)
    }

    private var resolvedColor: Color {
        if let fixed = tint.fixedColor { return fixed.color }
        return colorScheme == .dark ? .black : .white
    }
}
