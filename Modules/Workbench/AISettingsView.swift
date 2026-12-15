import SwiftUI
import DesignSystem
import SettingsStore
import AIEngine
import LocalInference
import LocalModels
import Core

/// Réglages de l'IA : moteur (Apple Intelligence, modèle local ou ton propre LLM), niveau, et chaque fonction désactivable.
struct AISettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AIChatModel.self) private var chat
    @Environment(LocalModelsModel.self) private var models

    var body: some View {
        @Bindable var settings = settings
        let enabled = settings.values.aiEnabled

        Section {
            Picker(selection: Binding(get: { models.selectedID }, set: { models.select($0) })) {
                ProviderItems(models: models.selectableModels, servers: models.servers)
            } label: {
                Text(l: "settings.ai.provider")
                Text(l: "settings.ai.provider.help")
            }
            .pickerStyle(.menu)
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

        AIServerSection()

        LocalModelsSection()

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
            Picker(selection: $settings.values.aiCreativity) {
                Text(l: "settings.ai.creativity.automatic").tag(AICreativity.automatic)
                Text(l: "settings.ai.creativity.precise").tag(AICreativity.precise)
                Text(l: "settings.ai.creativity.balanced").tag(AICreativity.balanced)
                Text(l: "settings.ai.creativity.creative").tag(AICreativity.creative)
            } label: {
                Text(l: "settings.ai.creativity")
                Text(l: "settings.ai.creativity.help")
            }
            .pickerStyle(.menu)
            Picker(selection: Binding(get: { settings.values.aiContextSize },
                                      set: { models.setContextSize($0) })) {
                Text(l: "settings.ai.context.automatic").tag(0)
                ForEach([2048, 4096, 8192, 16_384], id: \.self) { size in
                    Text(String(format: L("settings.ai.context.tokens"), size)).tag(size)
                }
            } label: {
                Text(l: "settings.ai.context")
                Text(l: "settings.ai.context.help")
            }
            .pickerStyle(.menu)
            TextField(text: $settings.values.aiCustomInstructions,
                      prompt: Text(l: "settings.ai.instructions.placeholder"), axis: .vertical) {
                Text(l: "settings.ai.instructions")
                Text(l: "settings.ai.instructions.help")
            }
            .lineLimit(2...5)
        } header: {
            Text(l: "settings.ai.model")
        }
        .disabled(!enabled)

        Section {
            ForEach(LocalModelsModel.separateUses, id: \.self) { use in
                Picker(selection: Binding(get: { models.selectedID(for: use) },
                                          set: { models.select($0, for: use) })) {
                    Text(l: "settings.ai.use.sameAsChat").tag("")
                    ProviderItems(models: models.selectableModels, servers: models.servers)
                } label: {
                    Text(L(dynamic: "settings.ai.use." + use.rawValue))
                }
                .pickerStyle(.menu)
            }
        } header: {
            Text(l: "settings.ai.uses")
        } footer: {
            Text(l: "settings.ai.uses.help")
                .font(.caption)
                .foregroundStyle(.secondary)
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
            Toggle(isOn: $settings.values.aiWritesDirectly) {
                Text(l: "settings.ai.writesDirectly")
                Text(l: "settings.ai.writesDirectly.help")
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

/// Choix de moteur : Apple Intelligence, les serveurs de l'utilisateur puis les modèles installés.
private struct ProviderItems: View {
    let models: [InstalledModel]
    let servers: [AIServer]

    var body: some View {
        Text(verbatim: "Apple Intelligence").tag(ProviderChoice.appleID)
        ForEach(servers) { server in
            Text(verbatim: [server.displayName, server.model].filter { !$0.isEmpty }
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                .joined(separator: " · "))
                .tag(server.providerID)
        }
        ForEach(models) { model in
            Text(verbatim: [model.catalogModel?.name ?? model.displayName, model.quantization?.rawValue]
                .compactMap { $0 }.joined(separator: " · "))
                .tag(ProviderChoice.id(for: model))
        }
    }
}
