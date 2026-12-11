import SwiftUI
import DesignSystem
import SettingsStore
import AIEngine

/// Réglages de l'IA : état d'Apple Intelligence, niveau, et chaque fonction désactivable.
struct AISettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AIChatModel.self) private var chat

    var body: some View {
        @Bindable var settings = settings
        let enabled = settings.values.aiEnabled

        Section {
            LabeledContent {
                Text(chat.provider.displayName)
                    .foregroundStyle(.secondary)
            } label: {
                Text(l: "settings.ai.provider")
            }
            switch chat.availability {
            case .available:
                Label {
                    Text(l: "ai.status.available")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            case .unavailable(let reasonKey):
                Label {
                    Text(L(dynamic: reasonKey))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }

            Toggle(isOn: $settings.values.aiEnabled) {
                Text(l: "settings.ai.enabled")
                Text(l: "settings.ai.enabled.help")
            }
        } header: {
            Text(l: "settings.ai")
        }

        Section {
            Picker(selection: $settings.values.experienceLevel) {
                Text(l: "onboarding.level.beginner").tag(ExperienceLevel.beginner)
                Text(l: "onboarding.level.intermediate").tag(ExperienceLevel.intermediate)
                Text(l: "onboarding.level.advanced").tag(ExperienceLevel.advanced)
            } label: {
                Text(l: "settings.ai.level")
                Text(l: "settings.ai.level.help")
            }
            .pickerStyle(.menu)
        } header: {
            Text(l: "settings.ai.level.section")
        }
        .disabled(!enabled)

        Section {
            Toggle(isOn: $settings.values.aiEditorMenuEnabled) {
                Text(l: "settings.ai.editorMenu")
                Text(l: "settings.ai.editorMenu.help")
            }
            Toggle(isOn: $settings.values.aiErrorHelpEnabled) {
                Text(l: "settings.ai.errorHelp")
                Text(l: "settings.ai.errorHelp.help")
            }
            Toggle(isOn: $settings.values.aiInlineCompletionEnabled) {
                Text(l: "settings.ai.inline")
                Text(l: "settings.ai.inline.help")
            }
            Toggle(isOn: $settings.values.aiAutoOpenPanel) {
                Text(l: "settings.ai.autoOpen")
                Text(l: "settings.ai.autoOpen.help")
            }
            Toggle(isOn: $settings.values.aiReadsProjectFiles) {
                Text(l: "settings.ai.projectFiles")
                Text(l: "settings.ai.projectFiles.help")
            }
        } header: {
            Text(l: "settings.ai.features")
        }
        .disabled(!enabled)

        Section {
            Label {
                Text(l: "settings.ai.privacy")
            } icon: { Image(systemName: "lock.fill") }
                .foregroundStyle(.secondary)
                .font(.caption)
        }
    }
}
