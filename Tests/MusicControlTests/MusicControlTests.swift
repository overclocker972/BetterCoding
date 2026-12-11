import AppKit
import Foundation
import Synchronization
import Testing
@testable import MusicControl

/// Faux lecteurs : états fixés à l'avance, commandes enregistrées.
final class FakeMusicBackend: MusicBackend {
    let statuses: Mutex<[MusicSource: MusicStatus]>
    let commands = Mutex<[(MusicCommand, MusicSource)]>([])
    let artworkRequests = Mutex(0)
    let artworkData: Data?

    init(_ statuses: [MusicSource: MusicStatus], artwork: Data? = nil) {
        self.statuses = Mutex(statuses)
        self.artworkData = artwork
    }

    func artwork(of source: MusicSource) async -> Data? {
        artworkRequests.withLock { $0 += 1 }
        return artworkData
    }

    func isRunning(_ source: MusicSource) -> Bool {
        statuses.withLock { ($0[source] ?? .notRunning) != .notRunning }
    }

    func status(of source: MusicSource) async -> MusicStatus {
        statuses.withLock { $0[source] ?? .notRunning }
    }

    func perform(_ command: MusicCommand, on source: MusicSource) async -> Bool {
        commands.withLock { $0.append((command, source)) }
        return true
    }
}

private func track(_ source: MusicSource, _ state: PlaybackState, title: String = "Titre",
                   id: String = "1") -> MusicStatus {
    .track(NowPlaying(source: source, state: state, title: title, artist: "Artiste",
                      duration: 200, position: 10, volume: 50, trackID: id))
}

/// Petite image PNG valide.
private func pngData() -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    return rep.representation(using: .png, properties: [:])!
}

@Suite("Scripts des lecteurs")
struct MusicScriptsTests {
    let sep = MusicScripts.separator

    @Test func parsesPlayingTrack() {
        let text = ["playing", "Song", "Artist", "Album", "245.5", "12.25", "70", "abc"].joined(separator: sep)
        let status = MusicScripts.parseStatus(text, source: .appleMusic)
        #expect(status == .track(NowPlaying(source: .appleMusic, state: .playing, title: "Song", artist: "Artist",
                                            album: "Album", duration: 245.5, position: 12.25, volume: 70, trackID: "abc")))
    }

    @Test func parsesCommaDecimalsAndExponents() {
        let text = ["paused", "Chanson", "", "", "2,4558E+2", "3,5", "42", "x"].joined(separator: sep)
        guard case .track(let track) = MusicScripts.parseStatus(text, source: .spotify) else {
            Issue.record("lecture attendue"); return
        }
        #expect(track.state == .paused)
        #expect(track.duration == 245.58)
        #expect(track.position == 3.5)
        #expect(track.volume == 42)
        #expect(track.source == .spotify)
    }

    @Test func parsesStoppedAndMalformed() {
        #expect(MusicScripts.parseStatus("stopped\n", source: .appleMusic) == .stopped)
        #expect(MusicScripts.parseStatus("n'importe quoi", source: .appleMusic) == .unavailable("n'importe quoi"))
    }

    @Test func scriptsTargetTheRightApp() {
        let music = MusicScripts.status(for: .appleMusic)
        let spotify = MusicScripts.status(for: .spotify)
        #expect(music.contains("tell application \"Music\""))
        #expect(music.contains("persistent ID"))
        #expect(spotify.contains("tell application \"Spotify\""))
        #expect(spotify.contains("/ 1000"))
    }

    @Test func commandsAreClamped() {
        #expect(MusicScripts.command(.setVolume(150), for: .spotify).contains("set sound volume to 100"))
        #expect(MusicScripts.command(.setVolume(-3), for: .spotify).contains("set sound volume to 0"))
        #expect(MusicScripts.command(.seek(12.345), for: .appleMusic).contains("set player position to 12.35")
                || MusicScripts.command(.seek(12.345), for: .appleMusic).contains("set player position to 12.34"))
        #expect(MusicScripts.command(.playPause, for: .appleMusic).contains("playpause"))
        #expect(MusicScripts.command(.next, for: .appleMusic).contains("next track"))
    }
}

@Suite("Modèle du mini-lecteur")
@MainActor
struct MusicPlayerModelTests {
    @Test func nothingRunning() async {
        let model = MusicPlayerModel(backend: FakeMusicBackend([:]))
        await model.refresh()
        #expect(model.nowPlaying == nil)
        #expect(model.activeSource == nil)
        #expect(model.unauthorizedSource == nil)
    }

    @Test func automaticModePicksThePlayingSource() async {
        let backend = FakeMusicBackend([.appleMusic: track(.appleMusic, .paused), .spotify: track(.spotify, .playing)])
        let model = MusicPlayerModel(backend: backend)
        await model.refresh()
        #expect(model.nowPlaying?.source == .spotify)
        #expect(model.activeSource == .spotify)
    }

    @Test func pausedSourceIsUsedWhenNothingPlays() async {
        let backend = FakeMusicBackend([.appleMusic: .stopped, .spotify: track(.spotify, .paused)])
        let model = MusicPlayerModel(backend: backend)
        await model.refresh()
        #expect(model.nowPlaying?.state == .paused)
        #expect(model.activeSource == .spotify)
    }

    @Test func runningButStoppedSourceStaysActive() async {
        let model = MusicPlayerModel(backend: FakeMusicBackend([.appleMusic: .stopped]))
        await model.refresh()
        #expect(model.nowPlaying == nil)
        #expect(model.activeSource == .appleMusic)
    }

    @Test func preferenceRestrictsTheChoice() async {
        let backend = FakeMusicBackend([.appleMusic: track(.appleMusic, .paused), .spotify: track(.spotify, .playing)])
        let model = MusicPlayerModel(backend: backend)
        model.preferredSource = .appleMusic
        await model.refresh()
        #expect(model.nowPlaying?.source == .appleMusic)
    }

    @Test func reportsMissingAuthorization() async {
        let model = MusicPlayerModel(backend: FakeMusicBackend([.spotify: .notAuthorized]))
        await model.refresh()
        #expect(model.unauthorizedSource == .spotify)
        #expect(model.nowPlaying == nil)
    }

    @Test func commandsGoToTheActiveSourceWithOptimisticUpdate() async {
        let backend = FakeMusicBackend([.spotify: track(.spotify, .playing)])
        let model = MusicPlayerModel(backend: backend)
        await model.refresh()
        // Le faux lecteur ne change pas d'état : on vérifie l'envoi, puis l'état optimiste avant rafraîchissement.
        backend.statuses.withLock { $0[.spotify] = track(.spotify, .paused) }
        await model.send(.playPause)
        let sent = backend.commands.withLock { $0.map { "\($0.0)-\($0.1)" } }
        #expect(sent == ["playPause-spotify"])
        #expect(model.nowPlaying?.state == .paused)

        await model.send(.setVolume(80))
        #expect(backend.commands.withLock { $0.last?.0 } == .setVolume(80))
    }

    @Test func noCommandWithoutPlayer() async {
        let backend = FakeMusicBackend([:])
        let model = MusicPlayerModel(backend: backend)
        await model.refresh()
        await model.send(.next)
        #expect(backend.commands.withLock { $0.isEmpty })
    }

    @Test func positionAdvancesOnlyWhilePlaying() async {
        let backend = FakeMusicBackend([.appleMusic: track(.appleMusic, .playing)])
        let model = MusicPlayerModel(backend: backend)
        await model.refresh()
        let later = model.updatedAt.addingTimeInterval(5)
        #expect(model.position(at: later) == 15)
        #expect(model.position(at: model.updatedAt.addingTimeInterval(1000)) == 200)

        backend.statuses.withLock { $0[.appleMusic] = track(.appleMusic, .paused) }
        await model.refresh()
        #expect(model.position(at: model.updatedAt.addingTimeInterval(5)) == 10)
    }

    @Test func artworkIsLoadedOncePerTrack() async {
        let backend = FakeMusicBackend([.spotify: track(.spotify, .playing)], artwork: pngData())
        let model = MusicPlayerModel(backend: backend)
        await model.refresh()
        await model.refresh()
        #expect(model.artwork != nil)
        #expect(backend.artworkRequests.withLock { $0 } == 1)

        backend.statuses.withLock { $0[.spotify] = track(.spotify, .playing, id: "2") }
        await model.refresh()
        #expect(backend.artworkRequests.withLock { $0 } == 2)

        backend.statuses.withLock { $0[.spotify] = .stopped }
        await model.refresh()
        #expect(model.artwork == nil)
    }

    @Test func artworkCanBeTurnedOff() async {
        let backend = FakeMusicBackend([.appleMusic: track(.appleMusic, .playing)], artwork: pngData())
        let model = MusicPlayerModel(backend: backend)
        model.loadsArtwork = false
        await model.refresh()
        #expect(model.artwork == nil)
        #expect(backend.artworkRequests.withLock { $0 } == 0)
    }

    @Test func pollingWaitsWhileNotAllowed() async throws {
        let backend = FakeMusicBackend([.appleMusic: track(.appleMusic, .playing)])
        let model = MusicPlayerModel(backend: backend)
        model.shouldPoll = { false }
        model.start(interval: .milliseconds(10))
        try await Task.sleep(for: .milliseconds(80))
        model.stop()
        #expect(model.nowPlaying == nil)
    }
}
