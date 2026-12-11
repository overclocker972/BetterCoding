import SwiftUI
import AppKit
import DesignSystem
import SettingsStore
import MusicControl

/// Réglages du mini-lecteur : activation, lecteur suivi, barre d'outils, pochette.
struct MusicSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MusicPlayerModel.self) private var music

    var body: some View {
        @Bindable var settings = settings

        Section {
            Toggle(isOn: $settings.values.musicEnabled) {
                Text(l: "settings.music.enabled")
                Text(l: "settings.music.enabled.help")
            }

            LabeledContent {
                Picker(selection: $settings.values.musicSource) {
                    Text(l: "settings.music.source.auto").tag("auto")
                    ForEach(MusicSource.allCases, id: \.self) { source in
                        Text(verbatim: source.displayName).tag(source.rawValue)
                    }
                } label: { EmptyView() }
                .pickerStyle(.menu)
                .fixedSize()
            } label: {
                Text(l: "settings.music.source")
                Text(l: "settings.music.source.help")
            }
            .disabled(!settings.values.musicEnabled)

            Toggle(isOn: $settings.values.musicShowInToolbar) {
                Text(l: "settings.music.showInToolbar")
                Text(l: "settings.music.showInToolbar.help")
            }
            .disabled(!settings.values.musicEnabled)

            Toggle(isOn: $settings.values.musicShowArtwork) {
                Text(l: "settings.music.artwork")
            }
            .disabled(!settings.values.musicEnabled)
        } header: {
            Text(l: "settings.music")
        }

        Section {
            LabeledContent {
                Text(verbatim: status)
                    .foregroundStyle(.secondary)
            } label: {
                Text(l: "settings.music.status")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(l: "settings.music.permission")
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
        } header: {
            Text(l: "settings.music.access")
        }
    }

    private var status: String {
        guard settings.values.musicEnabled else { return L("settings.music.status.off") }
        if let source = music.unauthorizedSource {
            return L("settings.music.status.blocked \(source.displayName)")
        }
        if let track = music.nowPlaying {
            return "\(track.source.displayName) · \(track.title)"
        }
        if let source = music.activeSource { return source.displayName }
        return L("settings.music.status.none")
    }
}
