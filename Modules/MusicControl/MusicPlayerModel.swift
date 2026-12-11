public import Foundation
public import Observation
public import AppKit

/// État du mini-lecteur : choisit le lecteur actif, rafraîchit l'état et envoie les commandes.
@MainActor
@Observable
public final class MusicPlayerModel {
    /// Lecteur imposé par l'utilisateur ; `nil` = automatique (celui qui joue).
    public var preferredSource: MusicSource? {
        didSet { if oldValue != preferredSource { Task { await refresh() } } }
    }
    public private(set) var nowPlaying: NowPlaying?
    /// Lecteur ouvert que le mini-lecteur pilote, même s'il ne joue rien.
    public private(set) var activeSource: MusicSource?
    /// Lecteur ouvert que BetterCoding n'a pas le droit de piloter.
    public private(set) var unauthorizedSource: MusicSource?
    /// Moment de la dernière lecture de l'état (pour faire avancer la position à l'écran).
    public private(set) var updatedAt = Date.distantPast
    public private(set) var isRunning = false
    /// Pochette du morceau en cours.
    public private(set) var artwork: NSImage?
    /// Charger les pochettes (réglage de l'utilisateur).
    public var loadsArtwork = true {
        didSet {
            guard oldValue != loadsArtwork else { return }
            artwork = nil
            artworkTrackID = nil
            if loadsArtwork { Task { await refresh() } }
        }
    }
    /// Le suivi régulier ne tourne que si cette condition est vraie (ex. : l'app est au premier plan).
    /// Les notifications des lecteurs continuent, elles, de mettre l'état à jour.
    @ObservationIgnored public var shouldPoll: @MainActor () -> Bool = { true }

    @ObservationIgnored private let backend: any MusicBackend
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var lastSource: MusicSource?
    @ObservationIgnored private var artworkTrackID: String?

    public init(backend: any MusicBackend = AppleScriptMusicBackend()) {
        self.backend = backend
    }

    /// Démarre le suivi : rafraîchissement régulier, et immédiat quand un lecteur annonce un changement.
    public func start(interval: Duration = .seconds(2)) {
        guard loop == nil else { return }
        isRunning = true
        let center = DistributedNotificationCenter.default()
        for source in MusicSource.allCases {
            observers.append(center.addObserver(forName: Notification.Name(source.changeNotification),
                                                object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            })
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.shouldPoll() { await self.refresh() }
                // Plus lent quand rien ne joue : les notifications prennent le relais.
                let playing = self.nowPlaying?.state == .playing
                try? await Task.sleep(for: playing ? interval : interval * 3)
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        let center = DistributedNotificationCenter.default()
        observers.forEach(center.removeObserver)
        observers.removeAll()
        isRunning = false
    }

    public func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }

        let candidates = preferredSource.map { [$0] } ?? orderedSources
        let running = candidates.filter(backend.isRunning)
        var paused: NowPlaying?
        var unauthorized: MusicSource?
        var playing: NowPlaying?
        for source in running {
            switch await backend.status(of: source) {
            case .track(let track) where track.state == .playing:
                playing = track
            case .track(let track):
                if paused == nil { paused = track }
            case .notAuthorized:
                if unauthorized == nil { unauthorized = source }
            case .notRunning, .stopped, .unavailable:
                break
            }
            if playing != nil { break }
        }

        let track = playing ?? paused
        nowPlaying = track
        activeSource = track?.source ?? running.first
        unauthorizedSource = track == nil ? unauthorized : nil
        updatedAt = Date()
        if let source = track?.source { lastSource = source }
        await updateArtwork(for: track)
    }

    /// Recharge la pochette seulement quand le morceau change.
    private func updateArtwork(for track: NowPlaying?) async {
        guard loadsArtwork, let track else {
            if track == nil { artwork = nil; artworkTrackID = nil }
            return
        }
        let key = "\(track.source.rawValue):\(track.trackID)"
        guard key != artworkTrackID else { return }
        artworkTrackID = key
        let data = await backend.artwork(of: track.source)
        // Le morceau a pu changer pendant le chargement.
        guard artworkTrackID == key else { return }
        artwork = data.flatMap(NSImage.init(data:))
    }

    public func send(_ command: MusicCommand) async {
        guard let source = activeSource else { return }
        applyOptimistically(command)
        await backend.perform(command, on: source)
        await refresh()
    }

    /// Position estimée à un instant donné (avance toute seule pendant la lecture).
    public func position(at date: Date) -> Double? {
        guard let track = nowPlaying, let position = track.position else { return nil }
        guard track.state == .playing else { return position }
        let estimated = position + max(0, date.timeIntervalSince(updatedAt))
        return track.duration.map { min(estimated, $0) } ?? estimated
    }

    /// Le dernier lecteur utilisé passe en premier.
    private var orderedSources: [MusicSource] {
        guard let lastSource else { return MusicSource.allCases }
        return [lastSource] + MusicSource.allCases.filter { $0 != lastSource }
    }

    /// L'écran réagit tout de suite, avant la réponse du lecteur.
    private func applyOptimistically(_ command: MusicCommand) {
        guard var track = nowPlaying else { return }
        switch command {
        case .playPause:
            track.position = position(at: Date())
            track.state = track.state == .playing ? .paused : .playing
        case .setVolume(let volume):
            track.volume = min(max(volume, 0), 100)
        case .seek(let seconds):
            track.position = max(0, seconds)
        case .next, .previous:
            return
        }
        nowPlaying = track
        updatedAt = Date()
    }
}
