import Foundation

/// Textes AppleScript envoyés aux lecteurs, et lecture de leurs réponses.
enum MusicScripts {
    /// Séparateur des champs (caractère 31, « unit separator »), absent des titres.
    static let separator = "\u{1F}"

    static func status(for source: MusicSource) -> String {
        // Spotify donne la durée en millisecondes, Musique en secondes.
        let duration = source == .spotify ? "(duration of t) / 1000" : "duration of t"
        let identifier = source == .spotify ? "id of t" : "persistent ID of t"
        return """
        tell application "\(source.applicationName)"
            with timeout of 3 seconds
                if player state is stopped then return "stopped"
                if player state is paused then
                    set s to "paused"
                else
                    set s to "playing"
                end if
                set sep to character id 31
                set t to current track
                return s & sep & (name of t) & sep & (artist of t) & sep & (album of t) & sep & ((\(duration)) as text) & sep & (player position as text) & sep & (sound volume as text) & sep & (\(identifier))
            end timeout
        end tell
        """
    }

    /// Pochette du morceau en cours : octets de l'image (Musique) ou adresse web (Spotify).
    static func artwork(for source: MusicSource) -> String {
        let body = switch source {
        case .spotify: "return artwork url of current track"
        case .appleMusic: """
            set t to current track
            if (count of artworks of t) is 0 then return ""
            return raw data of artwork 1 of t
            """
        }
        return """
        tell application "\(source.applicationName)"
            with timeout of 3 seconds
                if player state is stopped then return ""
                \(body)
            end timeout
        end tell
        """
    }

    static func command(_ command: MusicCommand, for source: MusicSource) -> String {
        let body = switch command {
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        case .setVolume(let volume): "set sound volume to \(min(max(volume, 0), 100))"
        case .seek(let seconds): "set player position to \(String(format: "%.2f", max(0, seconds)))"
        }
        return """
        tell application "\(source.applicationName)"
            with timeout of 3 seconds
                \(body)
            end timeout
        end tell
        """
    }

    static func parseStatus(_ text: String, source: MusicSource) -> MusicStatus {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "stopped" { return .stopped }
        let fields = trimmed.components(separatedBy: separator)
        guard fields.count >= 8, let state = PlaybackState(rawValue: fields[0]) else {
            return .unavailable(trimmed)
        }
        return .track(NowPlaying(
            source: source,
            state: state,
            title: fields[1],
            artist: fields[2],
            album: fields[3],
            duration: number(fields[4]).flatMap { $0 > 0 ? $0 : nil },
            position: number(fields[5]).map { max(0, $0) },
            volume: number(fields[6]).map { Int($0.rounded()) },
            trackID: fields[7]
        ))
    }

    /// AppleScript écrit parfois les nombres avec une virgule (réglages régionaux) ou en notation « 1.2E+4 ».
    static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}
