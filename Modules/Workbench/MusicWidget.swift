import SwiftUI
import AppKit
import DesignSystem
import SettingsStore
import MusicControl

/// Mini-lecteur de la barre d'outils : morceau en cours et lecture/pause.
/// Un clic ouvre les commandes complètes.
struct MusicWidget: View {
    @Environment(MusicPlayerModel.self) private var music

    @ViewState private var showDetails = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                showDetails.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: music.unauthorizedSource != nil ? "exclamationmark.triangle" : "music.note")
                        .foregroundStyle(music.unauthorizedSource != nil ? Color.orange : Color.pink)
                        .imageScale(.small)
                    Text(verbatim: summary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 160, alignment: .leading)
                }
                .font(.caption)
                .padding(.leading, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("music.help"))

            if music.nowPlaying != nil {
                Button {
                    Task { await music.send(.playPause) }
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .imageScale(.small)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 8)
                .help(L(isPlaying ? "music.pause" : "music.play"))
            }
        }
        .popover(isPresented: $showDetails, arrowEdge: .bottom) {
            MusicDetailView()
        }
    }

    private var isPlaying: Bool { music.nowPlaying?.state == .playing }

    private var summary: String {
        if let source = music.unauthorizedSource { return source.displayName }
        guard let track = music.nowPlaying else {
            return music.activeSource?.displayName ?? ""
        }
        return track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)"
    }
}

/// Commandes complètes : pochette, progression, morceau précédent/suivant, volume.
struct MusicDetailView: View {
    @Environment(MusicPlayerModel.self) private var music
    @Environment(AppSettings.self) private var settings

    /// Valeurs pendant qu'on fait glisser un curseur (envoyées au lâcher).
    @ViewState private var draggedPosition: Double?
    @ViewState private var draggedVolume: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let source = music.unauthorizedSource {
                authorizationHelp(source)
            } else if let track = music.nowPlaying {
                header(track)
                progress(track)
                controls(track)
                volume(track)
            } else {
                Text(l: "music.nothingPlaying")
                    .foregroundStyle(.secondary)
            }
            if let source = music.activeSource ?? music.unauthorizedSource {
                Text(verbatim: source.displayName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func header(_ track: NowPlaying) -> some View {
        HStack(spacing: 12) {
            if settings.values.musicShowArtwork {
                Group {
                    if let artwork = music.artwork {
                        Image(nsImage: artwork)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "music.note")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.quaternary)
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: track.title)
                    .font(.headline)
                    .lineLimit(2)
                if !track.artist.isEmpty {
                    Text(verbatim: track.artist)
                        .lineLimit(1)
                }
                if !track.album.isEmpty {
                    Text(verbatim: track.album)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func progress(_ track: NowPlaying) -> some View {
        if let duration = track.duration {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let current = draggedPosition ?? music.position(at: context.date) ?? 0
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { current }, set: { draggedPosition = $0 }),
                           in: 0...max(duration, 1)) { editing in
                        if !editing, let target = draggedPosition {
                            Task {
                                await music.send(.seek(target))
                                draggedPosition = nil
                            }
                        }
                    }
                    .controlSize(.small)
                    .accessibilityLabel(L("music.position"))
                    HStack {
                        Text(verbatim: Self.time(current))
                        Spacer()
                        Text(verbatim: "-" + Self.time(max(0, duration - current)))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func controls(_ track: NowPlaying) -> some View {
        HStack(spacing: 28) {
            Spacer()
            controlButton("backward.fill", key: "music.previous") { await music.send(.previous) }
            controlButton(track.state == .playing ? "pause.fill" : "play.fill",
                          key: track.state == .playing ? "music.pause" : "music.play",
                          large: true) { await music.send(.playPause) }
            controlButton("forward.fill", key: "music.next") { await music.send(.next) }
            Spacer()
        }
    }

    private func controlButton(_ icon: String, key: String, large: Bool = false,
                               action: @escaping @MainActor () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: icon)
                .font(large ? .title2 : .title3)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L(dynamic: key))
        .accessibilityLabel(L(dynamic: key))
    }

    @ViewBuilder
    private func volume(_ track: NowPlaying) -> some View {
        if let level = track.volume {
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: Binding(get: { draggedVolume ?? Double(level) }, set: { draggedVolume = $0 }),
                       in: 0...100) { editing in
                    if !editing, let target = draggedVolume {
                        Task {
                            await music.send(.setVolume(Int(target.rounded())))
                            draggedVolume = nil
                        }
                    }
                }
                .controlSize(.small)
                .accessibilityLabel(L("music.volume"))
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
            }
            .imageScale(.small)
        }
    }

    private func authorizationHelp(_ source: MusicSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(l: "music.notAuthorized.title") } icon: {
                Image(systemName: "lock.fill").foregroundStyle(.orange)
            }
            .font(.headline)
            Text(l: "music.notAuthorized.body \(source.displayName)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Text(l: "music.notAuthorized.open")
            }
        }
    }

    /// « 3:07 », ou « 1:02:07 » au-delà d'une heure.
    static func time(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        let (hours, minutes, secs) = (total / 3600, (total % 3600) / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
