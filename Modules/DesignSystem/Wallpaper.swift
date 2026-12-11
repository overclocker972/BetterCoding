public import SwiftUI
public import Core
import ImageIO

/// Tout ce qu'il faut pour dessiner le fond d'une fenêtre.
public struct WallpaperStyle: Equatable, Sendable {
    public var kind: WallpaperKind
    public var preset: GradientPreset
    public var imagePath: String
    public var videoPath: String
    /// Flou du fond image/vidéo, en points.
    public var blur: Double
    public var veilTint: VeilTint
    public var veilOpacity: Double

    public init(kind: WallpaperKind = .gradient, preset: GradientPreset = .nebula,
                imagePath: String = "", videoPath: String = "", blur: Double = 0,
                veilTint: VeilTint = .automatic, veilOpacity: Double = 0.22) {
        self.kind = kind
        self.preset = preset
        self.imagePath = imagePath
        self.videoPath = videoPath
        self.blur = blur
        self.veilTint = veilTint
        self.veilOpacity = veilOpacity
    }
}

/// Fond de fenêtre complet : dégradé, image ou vidéo, puis voile teinté.
///
/// `animationAllowed` vient du mode économie. L'animation s'arrête aussi quand
/// la fenêtre n'est pas active ou quand « Réduire les animations » est activé.
/// Si l'image ou la vidéo est introuvable, le dégradé choisi la remplace.
public struct WallpaperView: View {
    public var style: WallpaperStyle
    public var animationAllowed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var appearsActive

    public init(style: WallpaperStyle, animationAllowed: Bool = true) {
        self.style = style
        self.animationAllowed = animationAllowed
    }

    private var paused: Bool { !animationAllowed || reduceMotion || !appearsActive }

    public var body: some View {
        ZStack {
            // Le dégradé reste dessous : il sert de repli et de fond pendant le chargement.
            GradientWallpaper(preset: style.preset, paused: paused || style.kind != .gradient)

            switch style.kind {
            case .gradient:
                EmptyView()
            case .image:
                ImageWallpaper(path: style.imagePath, blur: style.blur)
            case .video:
                VideoWallpaper(path: style.videoPath, blur: style.blur, paused: paused)
            }

            Veil(tint: style.veilTint, opacity: style.veilOpacity)
        }
        .ignoresSafeArea()
    }
}

/// Image de fond, chargée hors du fil principal et réduite à une taille raisonnable.
public struct ImageWallpaper: View {
    public var path: String
    public var blur: Double

    @ViewState private var image: CGImage?

    public init(path: String, blur: Double = 0) {
        self.path = path
        self.blur = blur
    }

    public var body: some View {
        GeometryReader { proxy in
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .blur(radius: blur, opaque: true)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .task(id: path) {
            let path = path
            let loaded = await Task.detached(priority: .utility) {
                WallpaperImageLoader.load(path: path, maxPixelSize: 3000)
            }.value
            withAnimation(.easeInOut(duration: 0.35)) { image = loaded }
        }
    }
}

/// Chargement d'image avec ImageIO : la vignette est décodée directement à la
/// bonne taille, sans charger une photo de 50 Mpx entière en mémoire.
public enum WallpaperImageLoader {
    public static func load(path: String, maxPixelSize: Int) -> CGImage? {
        guard !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
