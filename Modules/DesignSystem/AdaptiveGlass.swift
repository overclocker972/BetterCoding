public import SwiftUI

// MARK: - Politique Liquid Glass
//
// Tous les composants passent par ces modificateurs au lieu d'appeler
// `.glassEffect` directement. On peut ainsi basculer toute l'interface vers un
// design opaque depuis les réglages, et respecter « Réduire la transparence ».

// Clé écrite à la main : la macro `@Entry` de SwiftUI n'est fournie qu'avec Xcode.
private struct GlassEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

public extension EnvironmentValues {
    /// `false` quand l'utilisateur a désactivé le Liquid Glass dans les réglages.
    var glassEnabled: Bool {
        get { self[GlassEnabledKey.self] }
        set { self[GlassEnabledKey.self] = newValue }
    }
}

public extension View {
    /// Applique le Liquid Glass dans la forme donnée, ou un fond opaque propre
    /// si le verre est désactivé (réglage ou accessibilité).
    func adaptiveGlass(
        in shape: some Shape = Capsule(),
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(AdaptiveGlassModifier(shape: shape, tint: tint, interactive: interactive))
    }

    /// Style de bouton en verre, avec repli sur un bouton bordé.
    func adaptiveGlassButtonStyle(prominent: Bool = false) -> some View {
        modifier(AdaptiveGlassButtonModifier(prominent: prominent))
    }
}

/// Indique si le verre doit réellement être dessiné.
public struct GlassResolver: DynamicProperty {
    @Environment(\.glassEnabled) private var glassEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    public init() {}
    public var isActive: Bool { glassEnabled && !reduceTransparency }
}

private struct AdaptiveGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    private let glass = GlassResolver()

    func body(content: Content) -> some View {
        if glass.isActive {
            content.glassEffect(glassStyle, in: shape)
        } else {
            content
                .background(shape.fill(Palette.opaquePanel))
                .overlay(shape.stroke(Palette.hairline, lineWidth: 1))
        }
    }

    private var glassStyle: Glass {
        var style = Glass.regular
        if let tint { style = style.tint(tint) }
        if interactive { style = style.interactive() }
        return style
    }
}

private struct AdaptiveGlassButtonModifier: ViewModifier {
    let prominent: Bool
    private let glass = GlassResolver()

    func body(content: Content) -> some View {
        if glass.isActive {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
    }
}
