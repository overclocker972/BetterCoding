import SwiftUI
import Core
import DesignSystem
import SettingsStore

/// Réglages du moniteur de ressources : activation, intervalle, affichage dans la barre.
struct MonitorSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        Section {
            Toggle(isOn: $settings.values.monitorEnabled) {
                Text(l: "settings.monitor.enabled")
                Text(l: "settings.monitor.enabled.help")
            }

            LabeledContent {
                Picker(selection: $settings.values.monitorIntervalSeconds) {
                    Text(l: "settings.monitor.interval.value \(1)").tag(1)
                    Text(l: "settings.monitor.interval.value \(2)").tag(2)
                    Text(l: "settings.monitor.interval.value \(5)").tag(5)
                    Text(l: "settings.monitor.interval.value \(10)").tag(10)
                } label: { EmptyView() }
                .pickerStyle(.menu)
                .fixedSize()
            } label: {
                Text(l: "settings.monitor.interval")
            }
            .disabled(!settings.values.monitorEnabled)

            Toggle(isOn: $settings.values.monitorShowInToolbar) {
                Text(l: "settings.monitor.showInToolbar")
                Text(l: "settings.monitor.showInToolbar.help")
            }
            .disabled(!settings.values.monitorEnabled)
        } header: {
            Text(l: "settings.monitor")
        }

        Section {
            Label {
                Text(l: "settings.privacy.local")
            } icon: { Image(systemName: "lock.fill") }
                .foregroundStyle(.secondary)
                .font(.caption)
        }
    }
}
