public import SwiftUI
import AppKit
import AVFoundation

/// Vidéo de fond en boucle, sans son, remplissant la fenêtre (`aspectFill`).
///
/// `paused` arrête la lecture (fenêtre inactive, mode économie…) : l'image
/// en cours reste affichée et le décodage vidéo s'arrête.
public struct VideoWallpaper: View {
    public var path: String
    public var blur: Double
    public var paused: Bool

    public init(path: String, blur: Double = 0, paused: Bool = false) {
        self.path = path
        self.blur = blur
        self.paused = paused
    }

    public var body: some View {
        if !path.isEmpty, FileManager.default.isReadableFile(atPath: path) {
            LoopingVideoView(url: URL(fileURLWithPath: path), paused: paused)
                .blur(radius: blur, opaque: true)
                .clipped()
                .allowsHitTesting(false)
        }
    }
}

private struct LoopingVideoView: NSViewRepresentable {
    var url: URL
    var paused: Bool

    func makeNSView(context: Context) -> LoopingPlayerView {
        let view = LoopingPlayerView()
        view.load(url: url)
        view.setPaused(paused)
        return view
    }

    func updateNSView(_ view: LoopingPlayerView, context: Context) {
        if view.currentURL != url { view.load(url: url) }
        view.setPaused(paused)
    }

    static func dismantleNSView(_ view: LoopingPlayerView, coordinator: ()) {
        view.stop()
    }
}

/// Vue AppKit portant un `AVPlayerLayer` piloté par un `AVPlayerLooper`.
final class LoopingPlayerView: NSView {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let playerLayer = AVPlayerLayer()
    private(set) var currentURL: URL?
    private var isPaused = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(playerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non pris en charge") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func load(url: URL) {
        currentURL = url
        looper?.disableLooping()
        player.removeAllItems()
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)
        if !isPaused { player.play() }
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused, player.rate != 0 { player.pause() }
        if !paused, player.rate == 0 { player.play() }
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
    }
}
