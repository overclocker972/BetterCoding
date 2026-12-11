import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import Core
import DesignSystem
import SettingsStore

/// Section « Apparence » des réglages : galerie de fonds, voile, économie d'énergie, verre.
struct AppearanceSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @ViewState private var importing = false

    private let grid = [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 10)]

    var body: some View {
        @Bindable var settings = settings

        Section {
            LazyVGrid(columns: grid, alignment: .leading, spacing: 12) {
                ForEach(GradientPreset.allCases, id: \.self) { preset in
                    WallpaperTile(title: Text(l: LocalizedStringKey("wallpaper.preset.\(preset.rawValue)")),
                                  isSelected: isCurrent(preset)) {
                        GradientWallpaper(preset: preset, paused: true)
                    } action: {
                        settings.values.gradientPreset = preset
                        settings.values.wallpaperKind = .gradient
                    }
                }
                ForEach(settings.values.recentWallpapers, id: \.self) { path in
                    recentTile(path)
                }
            }
            .padding(.vertical, 4)

            WallpaperImportButtons(importing: $importing)
        } header: {
            Text(l: "wallpaper.title")
        } footer: {
            Text(l: "wallpaper.recent.help").font(.caption).foregroundStyle(.secondary)
        }

        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    ForEach(VeilTint.allCases, id: \.self) { tint in
                        TintSwatch(tint: tint, isSelected: settings.values.veilTint == tint) {
                            settings.values.veilTint = tint
                        }
                        .help(L(String.LocalizationValue("veil.tint.\(tint.rawValue)")))
                    }
                }
            } label: { Text(l: "veil.tint") }

            LabeledContent {
                HStack {
                    Slider(value: $settings.values.veilOpacity, in: AppearanceLimits.veilOpacity)
                    Text(verbatim: "\(Int((settings.values.veilOpacity * 100).rounded())) %")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            } label: { Text(l: "veil.opacity") }

            LabeledContent {
                HStack {
                    Slider(value: $settings.values.wallpaperBlur, in: AppearanceLimits.wallpaperBlur, step: 1)
                    Text(verbatim: "\(Int(settings.values.wallpaperBlur)) pt")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            } label: {
                Text(l: "wallpaper.blur")
                Text(l: "wallpaper.blur.help")
            }
            .disabled(settings.values.wallpaperKind == .gradient)
        } header: {
            Text(l: "veil.title")
        }

        Section {
            Picker(selection: $settings.values.energySaver) {
                Text(l: "energy.mode.automatic").tag(EnergySaverMode.automatic)
                Text(l: "energy.mode.always").tag(EnergySaverMode.always)
                Text(l: "energy.mode.never").tag(EnergySaverMode.never)
            } label: {
                Text(l: "energy.mode")
                Text(l: "energy.mode.help")
            }
            energyStatus
        } header: {
            Text(l: "energy.title")
        }

        Section {
            Toggle(isOn: $settings.values.glassEnabled) {
                Text(verbatim: "Liquid Glass")
                Text(l: "settings.glass.help")
            }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                Label { Text(l: "settings.glass.reduceTransparency") } icon: { Image(systemName: "info.circle") }
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Récents

    @ViewBuilder
    private func recentTile(_ path: String) -> some View {
        let kind = WallpaperFile.kind(of: path)
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        WallpaperTile(title: Text(verbatim: name), isSelected: isCurrent(path, kind: kind),
                      badge: kind == .video ? "play.fill" : nil) {
            FileThumbnail(path: path, kind: kind)
        } action: {
            guard FileManager.default.fileExists(atPath: path) else {
                WallpaperImport.forget(path, in: settings)
                return
            }
            settings.values.useWallpaperFile(path, kind: kind)
        }
        .help(path)
        .contextMenu {
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
                Text(l: "wallpaper.showInFinder")
            }
            Button(role: .destructive) { WallpaperImport.forget(path, in: settings) } label: {
                Text(l: "wallpaper.forget")
            }
        }
    }

    private func isCurrent(_ preset: GradientPreset) -> Bool {
        settings.values.wallpaperKind == .gradient && settings.values.gradientPreset == preset
    }

    private func isCurrent(_ path: String, kind: WallpaperKind) -> Bool {
        switch settings.values.wallpaperKind {
        case .gradient: false
        case .image: kind == .image && settings.values.wallpaperImagePath == path
        case .video: kind == .video && settings.values.wallpaperVideoPath == path
        }
    }


    // MARK: - Économie d'énergie

    @ViewBuilder
    private var energyStatus: some View {
        if let reason = EnergyMonitor.shared.pauseReason(for: settings.values.energySaver) {
            Label { Text(l: LocalizedStringKey("energy.paused.\(reason.rawValue)")) } icon: {
                Image(systemName: "pause.circle")
            }
            .foregroundStyle(.secondary)
        } else {
            Label { Text(l: "energy.running") } icon: { Image(systemName: "play.circle") }
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Fichiers de fond

enum WallpaperFile {
    /// Image ou vidéo, d'après l'extension du fichier.
    static func kind(of path: String) -> WallpaperKind {
        let ext = URL(fileURLWithPath: path).pathExtension
        if let type = UTType(filenameExtension: ext), type.conforms(to: .audiovisualContent) {
            return .video
        }
        return .image
    }
}

// MARK: - Import

/// Choisir une image ou une vidéo : l'app en garde une copie (`WallpaperLibrary`),
/// pour que le fond survive si le fichier d'origine est déplacé ou supprimé.
@MainActor
enum WallpaperImport {
    static func choose(_ kind: WallpaperKind, in settings: AppSettings) async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = kind == .video ? [.movie] : [.image]
        panel.message = kind == .video ? L("wallpaper.chooseVideo") : L("wallpaper.chooseImage")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // La copie d'une grosse vidéo peut prendre du temps : hors du fil principal.
        // Si elle échoue (disque plein…), on garde le fichier d'origine.
        let library = WallpaperLibrary.shared
        let path = (try? await Task.detached { try library.importFile(at: url) }.value) ?? url.path
        settings.values.useWallpaperFile(path, kind: kind)
        prune(settings)
    }

    /// Retire un fichier des récents et supprime la copie de l'app si plus rien ne l'utilise.
    static func forget(_ path: String, in settings: AppSettings) {
        settings.values.forgetWallpaperFile(path)
        prune(settings)
    }

    private static func prune(_ settings: AppSettings) {
        let inUse = settings.values.wallpaperFilesInUse
        let library = WallpaperLibrary.shared
        Task.detached(priority: .utility) { library.prune(keeping: inUse) }
    }
}

/// Les deux boutons « Choisir une image… » et « Choisir une vidéo… » (réglages et accueil).
struct WallpaperImportButtons: View {
    @Environment(AppSettings.self) private var settings
    @Binding var importing: Bool

    var body: some View {
        HStack {
            Button { run(.image) } label: {
                Label { Text(l: "wallpaper.chooseImage") } icon: { Image(systemName: "photo") }
            }
            Button { run(.video) } label: {
                Label { Text(l: "wallpaper.chooseVideo") } icon: { Image(systemName: "film") }
            }
            if importing {
                ProgressView().controlSize(.small)
                Text(l: "wallpaper.importing").foregroundStyle(.secondary)
            }
        }
        .disabled(importing)
    }

    private func run(_ kind: WallpaperKind) {
        importing = true
        Task {
            await WallpaperImport.choose(kind, in: settings)
            importing = false
        }
    }
}

// MARK: - Vignettes

/// Une vignette de la galerie (réglages et accueil) : aperçu 16:10, titre, contour quand elle est choisie.
struct WallpaperTile<Preview: View>: View {
    let title: Text
    let isSelected: Bool
    var badge: String?
    @ViewBuilder let preview: () -> Preview
    let action: () -> Void

    init(title: Text, isSelected: Bool, badge: String? = nil,
         @ViewBuilder preview: @escaping () -> Preview, action: @escaping () -> Void) {
        self.title = title
        self.isSelected = isSelected
        self.badge = badge
        self.preview = preview
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Color.clear
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .overlay { preview() }
                    .overlay(alignment: .bottomTrailing) {
                        if let badge {
                            Image(systemName: badge)
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(.black.opacity(0.45), in: Circle())
                                .padding(5)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                                          lineWidth: isSelected ? 3 : 1)
                    }
                title
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Vignette d'une image ou de la première image d'une vidéo, chargée hors du fil principal.
struct FileThumbnail: View {
    let path: String
    let kind: WallpaperKind
    @ViewState private var image: CGImage?
    @ViewState private var missing = false

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else if missing {
                Image(systemName: "questionmark.square.dashed")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: path) {
            let path = path, kind = kind
            let loaded = await Task.detached(priority: .utility) {
                await Self.thumbnail(path: path, kind: kind)
            }.value
            image = loaded
            missing = loaded == nil
        }
    }

    private static func thumbnail(path: String, kind: WallpaperKind) async -> CGImage? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        if kind == .video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 320)
            return try? await generator.image(at: .zero).image
        }
        return WallpaperImageLoader.load(path: path, maxPixelSize: 320)
    }
}

/// Pastille ronde d'une teinte de voile ; « automatique » est moitié noire, moitié blanche.
private struct TintSwatch: View {
    let tint: VeilTint
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            swatch
                .frame(width: 22, height: 22)
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1) }
                .padding(3)
                .overlay {
                    if isSelected { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L(String.LocalizationValue("veil.tint.\(tint.rawValue)")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var swatch: some View {
        if let color = tint.fixedColor {
            Circle().fill(color.color)
        } else {
            Circle()
                .fill(.white)
                .overlay {
                    Circle().fill(.black).mask {
                        HStack(spacing: 0) { Color.black; Color.clear }
                    }
                }
        }
    }
}
