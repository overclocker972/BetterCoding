import Foundation

/// Lecteur de musique pilotable par AppleScript (aucune API privée).
public enum MusicSource: String, CaseIterable, Codable, Sendable {
    case appleMusic
    case spotify

    public var bundleIdentifier: String {
        switch self {
        case .appleMusic: "com.apple.Music"
        case .spotify: "com.spotify.client"
        }
    }

    /// Nom utilisé dans `tell application "…"`.
    public var applicationName: String {
        switch self {
        case .appleMusic: "Music"
        case .spotify: "Spotify"
        }
    }

    public var displayName: String {
        switch self {
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        }
    }

    /// Notification distribuée envoyée par l'app quand la lecture change.
    public var changeNotification: String {
        switch self {
        case .appleMusic: "com.apple.Music.playerInfo"
        case .spotify: "com.spotify.client.PlaybackStateChanged"
        }
    }
}

public enum PlaybackState: String, Sendable {
    case playing, paused, stopped
}

/// Morceau en cours dans un lecteur.
public struct NowPlaying: Equatable, Sendable {
    public var source: MusicSource
    public var state: PlaybackState
    public var title: String
    public var artist: String
    public var album: String
    /// Durée et position en secondes.
    public var duration: Double?
    public var position: Double?
    /// Volume du lecteur, de 0 à 100.
    public var volume: Int?
    /// Identifiant du morceau (sert à savoir quand recharger la pochette).
    public var trackID: String

    public init(source: MusicSource, state: PlaybackState, title: String, artist: String = "", album: String = "",
                duration: Double? = nil, position: Double? = nil, volume: Int? = nil, trackID: String = "") {
        self.source = source
        self.state = state
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.position = position
        self.volume = volume
        self.trackID = trackID
    }
}

/// Réponse d'un lecteur.
public enum MusicStatus: Equatable, Sendable {
    case notRunning
    /// L'utilisateur n'a pas autorisé BetterCoding à piloter ce lecteur.
    case notAuthorized
    case stopped
    case track(NowPlaying)
    case unavailable(String)
}

public enum MusicCommand: Equatable, Sendable {
    case playPause
    case next
    case previous
    case setVolume(Int)
    case seek(Double)
}
