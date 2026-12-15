import SwiftUI
import DesignSystem
import SettingsStore

/// Bascule Live / Classique et boutons Exécuter / Arrêter.
struct RunControls: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LiveCoordinator.self) private var live

    /// Bulle d'aide avec le raccourci choisi dans les réglages.
    private func helpText(_ title: String, _ action: ShortcutAction) -> String {
        guard let keys = settings.values.shortcutText(action) else { return title }
        return title + " (" + keys + ")"
    }

    var body: some View {
        @Bindable var settings = settings
        HStack(spacing: 8) {
            Picker(selection: $settings.values.liveModeEnabled) {
                Text(l: "run.mode.live").tag(true)
                Text(l: "run.mode.classic").tag(false)
            } label: { EmptyView() }
            .pickerStyle(.segmented)
            .fixedSize()
            .help(helpText(L("menu.run.live"), .liveMode))

            if live.isRunning {
                Button { live.stop() } label: {
                    Label { Text(l: "run.stop") } icon: { Image(systemName: "stop.fill") }
                }
                .help(helpText(L("run.stop"), .stop))
            } else {
                Button { live.runManually() } label: {
                    Label { Text(l: "run.run") } icon: { Image(systemName: "play.fill") }
                }
                .help(helpText(L("run.run"), .run))
            }
        }
    }
}

