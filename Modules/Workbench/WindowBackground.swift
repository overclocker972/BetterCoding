public import SwiftUI
import Core
import DesignSystem
import SettingsStore

extension SettingsValues {
    /// Fond de fenêtre décrit par les réglages d'apparence.
    var wallpaperStyle: WallpaperStyle {
        WallpaperStyle(kind: wallpaperKind, preset: gradientPreset,
                       imagePath: wallpaperImagePath, videoPath: wallpaperVideoPath,
                       blur: wallpaperBlur, veilTint: veilTint, veilOpacity: veilOpacity)
    }
}

/// Fond des fenêtres de l'app (principale et aperçu détaché), lu dans les réglages.
/// Les fonds animés et vidéo se mettent en pause selon le mode économie.
struct WindowBackground: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let mode = settings.values.energySaver
        WallpaperView(style: settings.values.wallpaperStyle,
                      animationAllowed: EnergyMonitor.shared.pauseReason(for: mode) == nil)
    }
}
