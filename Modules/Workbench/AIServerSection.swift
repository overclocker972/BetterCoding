import SwiftUI
import Core
import AIEngine
import DesignSystem

/// Réglages → IA → Ton propre LLM : serveurs compatibles OpenAI (Ollama, LM Studio, llama-server, API).
///
/// Un serveur ajouté devient le moteur principal : chat, écriture dans l'éditeur, corrections,
/// autocomplétion, débogage et leçons passent alors par lui.
struct AIServerSection: View {
    @Environment(LocalModelsModel.self) private var models
    @ViewState private var editing: AIServerDraft?
    @ViewState private var pendingDelete: AIServer?

    var body: some View {
        Section {
            if models.servers.isEmpty {
                Text(l: "aiserver.empty")
                    .foregroundStyle(.secondary)
            }
            ForEach(models.servers) { server in
                AIServerRow(server: server,
                            inUse: models.selectedID == server.providerID,
                            onUse: { models.select(server.providerID) },
                            onEdit: { editing = AIServerDraft(server: server, isNew: false) },
                            onDelete: { pendingDelete = server })
            }
            Button {
                editing = AIServerDraft(server: AIServer(), isNew: true)
            } label: {
                Label { Text(l: "aiserver.add") } icon: { Image(systemName: "plus") }
            }
        } header: {
            Text(l: "aiserver.section")
        } footer: {
            Text(l: "aiserver.section.help")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .sheet(item: $editing) { draft in
            AIServerEditor(draft: draft)
        }
        .confirmationDialog(
            Text(String(format: L("aiserver.delete.confirm"), pendingDelete?.displayName ?? "")),
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
        ) {
            Button(role: .destructive) {
                if let server = pendingDelete { models.deleteServer(server) }
                pendingDelete = nil
            } label: {
                Text(l: "aiserver.delete")
            }
        }
    }
}

/// Serveur en cours de création ou de modification.
struct AIServerDraft: Identifiable {
    var server: AIServer
    var isNew: Bool
    var id: String { server.id }
}

private struct AIServerRow: View {
    let server: AIServer
    let inUse: Bool
    let onUse: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: server.isLocal ? "desktopcomputer" : "cloud")
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: server.displayName)
                Text(verbatim: [server.model, server.host ?? server.baseURL]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if inUse {
                Label { Text(l: "aiserver.inUse") } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .font(.caption)
            } else {
                Button(action: onUse) { Text(l: "aiserver.use") }
            }
            Button(action: onEdit) { Image(systemName: "pencil") }
                .buttonStyle(.borderless)
                .help(L("aiserver.edit"))
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(L("aiserver.delete"))
        }
    }
}

/// Fiche d'un serveur : adresse, modèle, clé facultative et test de connexion.
struct AIServerEditor: View {
    enum TestState: Equatable {
        case idle
        case testing
        case success(Int)
        case failure(String)
    }

    /// Préréglages : nom affiché et adresse par défaut.
    static let presets: [(name: String, url: String)] = [
        ("Ollama", AIServer.ollamaURL),
        ("LM Studio", AIServer.lmStudioURL),
        ("llama-server", AIServer.llamaServerURL),
    ]

    @Environment(LocalModelsModel.self) private var models
    @Environment(\.dismiss) private var dismiss
    @ViewState private var server: AIServer
    @ViewState private var apiKey = ""
    @ViewState private var removeKey = false
    @ViewState private var available: [String] = []
    @ViewState private var test: TestState = .idle
    private let isNew: Bool

    init(draft: AIServerDraft) {
        _server = ViewState(initialValue: draft.server)
        isNew = draft.isNew
    }

    private var hasStoredKey: Bool { !isNew && !removeKey && models.hasAPIKey(server) }

    private var cleaned: AIServer {
        var copy = server
        copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.baseURL = copy.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.model = copy.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    private var canSave: Bool { cleaned.normalizedBase != nil && !cleaned.model.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(text: $server.name, prompt: Text(verbatim: "Ollama")) {
                        Text(l: "aiserver.name")
                    }
                    TextField(text: $server.baseURL, prompt: Text(verbatim: AIServer.ollamaURL)) {
                        Text(l: "aiserver.url")
                        Text(l: "aiserver.url.help")
                    }
                    HStack {
                        ForEach(Self.presets, id: \.url) { preset in
                            Button {
                                server.baseURL = preset.url
                                if server.name.isEmpty || Self.presets.contains(where: { $0.name == server.name }) {
                                    server.name = preset.name
                                }
                                available = []
                                test = .idle
                            } label: {
                                Text(verbatim: preset.name)
                            }
                        }
                    }
                    .controlSize(.small)
                    if cleaned.normalizedBase != nil, !cleaned.isLocal {
                        Label {
                            Text(l: "aiserver.remote.warning")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .font(.caption)
                    }
                } header: {
                    Text(l: "aiserver.connection")
                }

                Section {
                    SecureField(text: $apiKey,
                                prompt: Text(l: hasStoredKey ? "aiserver.key.keep" : "aiserver.key.placeholder")) {
                        Text(l: "aiserver.key")
                        Text(l: "aiserver.key.help")
                    }
                    if hasStoredKey {
                        Button(role: .destructive) {
                            removeKey = true
                            apiKey = ""
                        } label: {
                            Text(l: "aiserver.key.remove")
                        }
                        .controlSize(.small)
                    }
                }

                Section {
                    HStack {
                        TextField(text: $server.model, prompt: Text(verbatim: "qwen2.5-coder:7b")) {
                            Text(l: "aiserver.model")
                            Text(l: "aiserver.model.help")
                        }
                        if !available.isEmpty {
                            Menu {
                                ForEach(available, id: \.self) { name in
                                    Button { server.model = name } label: { Text(verbatim: name) }
                                }
                            } label: {
                                Image(systemName: "list.bullet")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .help(L("aiserver.model.pick"))
                        }
                    }
                    Picker(selection: $server.contextSize) {
                        ForEach([4096, 8192, 16_384, 32_768, 65_536, 131_072], id: \.self) { size in
                            Text(String(format: L("settings.ai.context.tokens"), size)).tag(size)
                        }
                    } label: {
                        Text(l: "aiserver.context")
                        Text(l: "aiserver.context.help")
                    }
                    .pickerStyle(.menu)
                    HStack {
                        Button(action: runTest) {
                            Label { Text(l: "aiserver.test") } icon: { Image(systemName: "bolt.horizontal") }
                        }
                        .disabled(cleaned.normalizedBase == nil || test == .testing)
                        testStatus
                    }
                } header: {
                    Text(l: "aiserver.model.section")
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button(role: .cancel) { dismiss() } label: { Text(l: "common.cancel") }
                    .keyboardShortcut(.cancelAction)
                Button(action: save) { Text(l: isNew ? "aiserver.add.confirm" : "aiserver.save") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(12)
        }
        .frame(width: 540, height: 600)
    }

    @ViewBuilder private var testStatus: some View {
        switch test {
        case .idle:
            EmptyView()
        case .testing:
            ProgressView().controlSize(.small)
        case .success(let count):
            Label {
                Text(String(format: L("aiserver.test.success"), count))
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .font(.caption)
        case .failure(let message):
            Label {
                Text(verbatim: message).lineLimit(3)
            } icon: {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            }
            .font(.caption)
        }
    }

    /// Clé à utiliser pour le test : celle tapée, sinon celle du Trousseau.
    private var keyForTest: String? {
        let typed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        return hasStoredKey ? APIKeyStore.key(for: server.id) : nil
    }

    private func runTest() {
        let target = cleaned
        let key = keyForTest
        test = .testing
        Task {
            do {
                let names = try await OpenAICompatibleProvider.listModels(server: target, apiKey: key)
                available = names
                if server.model.trimmingCharacters(in: .whitespaces).isEmpty, let first = names.first {
                    server.model = first
                }
                test = .success(names.count)
            } catch {
                test = .failure(Self.describe(error))
            }
        }
    }

    private func save() {
        let target = cleaned
        let typed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if isNew {
            models.addServer(target, apiKey: typed)
        } else {
            // nil = garder la clé actuelle ; "" = la supprimer.
            models.updateServer(target, apiKey: !typed.isEmpty ? typed : (removeKey ? "" : nil))
        }
        dismiss()
    }

    static func describe(_ error: any Error) -> String {
        switch error as? AIProviderError {
        case .unavailable(let key):
            return L(dynamic: key)
        case .other(let message):
            return message
        case .contextTooLarge:
            return L("aiserver.unavailable.context")
        default:
            return error.localizedDescription
        }
    }
}
