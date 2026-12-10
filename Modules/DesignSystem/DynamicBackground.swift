public import SwiftUI

/// Fond dynamique provisoire (dégradé maillé animé).
///
/// L'animation se met en pause quand la fenêtre n'est pas active ou quand
/// « Réduire les animations » est activé. Le moteur complet (image, vidéo,
/// galerie, mode économie batterie/chaleur) arrive à l'étape 1.
public struct DynamicBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var appearsActive

    public init() {}

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !appearsActive)) { context in
            let t = Float(context.date.timeIntervalSinceReferenceDate)
            MeshGradient(width: 3, height: 3, points: Self.points(at: t), colors: Self.colors)
        }
        .ignoresSafeArea()
    }

    private static let colors: [Color] = [
        Color(red: 0.06, green: 0.05, blue: 0.18), Color(red: 0.20, green: 0.10, blue: 0.42), Color(red: 0.05, green: 0.16, blue: 0.32),
        Color(red: 0.32, green: 0.12, blue: 0.48), Color(red: 0.10, green: 0.30, blue: 0.52), Color(red: 0.04, green: 0.38, blue: 0.44),
        Color(red: 0.08, green: 0.06, blue: 0.22), Color(red: 0.18, green: 0.08, blue: 0.36), Color(red: 0.03, green: 0.20, blue: 0.30),
    ]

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

/// Voile teinté posé sur le fond pour garantir la lisibilité.
public struct Veil: View {
    public var color: Color
    public var opacity: Double
    public init(color: Color = .black, opacity: Double = 0.22) {
        self.color = color
        self.opacity = opacity
    }
    public var body: some View {
        color.opacity(opacity).ignoresSafeArea().allowsHitTesting(false)
    }
}
