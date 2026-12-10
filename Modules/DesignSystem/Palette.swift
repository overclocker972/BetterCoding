public import SwiftUI
import AppKit

/// Couleurs de base de l'interface, adaptées automatiquement au mode clair/sombre.
public enum Palette {
    /// Fond de la zone d'édition : toujours opaque et immobile (règle de lisibilité).
    public static let editorBackground = dynamic(light: 0xFBFBFD, dark: 0x16161B)
    /// Fond des panneaux quand le Liquid Glass est désactivé.
    public static let opaquePanel = dynamic(light: 0xF2F2F5, dark: 0x1E1E24)
    /// Fond de la barre d'onglets de l'éditeur.
    public static let editorChrome = dynamic(light: 0xF0F0F3, dark: 0x1C1C22)
    /// Filet de séparation discret.
    public static let hairline = Color.primary.opacity(0.10)
    /// Couleur d'accent du mode Live.
    public static let live = Color(red: 0.20, green: 0.84, blue: 0.48)

    public static let panelCornerRadius: CGFloat = 18
    public static let panelSpacing: CGFloat = 10

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

public extension View {
    /// Panneau en Liquid Glass (barre latérale, panneau IA…) : laisse voir le fond.
    func glassPanel() -> some View {
        adaptiveGlass(in: RoundedRectangle(cornerRadius: Palette.panelCornerRadius, style: .continuous))
    }

    /// Panneau opaque et immobile (éditeur, sortie) : ne laisse jamais voir le fond animé.
    func solidPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: Palette.panelCornerRadius, style: .continuous)
        return background(shape.fill(Palette.editorBackground))
            .clipShape(shape)
            .overlay(shape.stroke(Palette.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}
