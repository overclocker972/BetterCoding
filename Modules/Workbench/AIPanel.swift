import SwiftUI
import AppKit
import Core
import DesignSystem
import SettingsStore
import AIEngine

/// Panneau de conversation IA (côté droit) : réponses en flux, blocs de code, arrêt.
///
/// Tout tourne sur le Mac avec Apple Intelligence : rien n'est envoyé en ligne.
struct AIPanel: View {
    @Environment(AIChatModel.self) private var chat
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AppSettings.self) private var settings
    @ViewState private var availability: AIAvailability = .available
    @ViewState private var scroll = ScrollPosition(edge: .bottom)
    @FocusState private var inputFocused: Bool

    var body: some View {
        @Bindable var chat = chat
        VStack(spacing: 0) {
            PanelHeader(systemImage: "sparkles", title: Text(l: "ai.title")) {
                HStack(spacing: 8) {
                    Toggle(isOn: $chat.codingMode) { Text(verbatim: "Code") }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .help(L("ai.codingMode.help"))
                    Button {
                        chat.reset()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(L("ai.clear"))
                    .disabled(chat.messages.isEmpty)
                    ProviderChip(availability: availability, name: chat.provider.displayName)
                }
            }

            if chat.messages.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(chat.messages) { message in
                            MessageRow(message: message)
                        }
                    }
                    .padding(12)
                }
                .scrollPosition($scroll)
                .defaultScrollAnchor(.bottom)
                .frame(maxHeight: .infinity)
                .onChange(of: chat.messages.last?.text) {
                    // Suit la réponse pendant qu'elle s'écrit.
                    if chat.isGenerating { scroll.scrollTo(edge: .bottom) }
                }
            }

            if chat.isGenerating {
                GenerationStatus()
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
            }

            inputBar(draft: $chat.draft)
        }
        .glassPanel()
        .onAppear { availability = chat.availability }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            availability = chat.availability
        }
    }

    // MARK: Saisie

    private func inputBar(draft: Binding<String>) -> some View {
        HStack(spacing: 8) {
            TextField(text: draft, axis: .vertical) {
                Text(l: chat.codingMode ? "ai.input.placeholder.code" : "ai.input.placeholder")
            }
            .textFieldStyle(.plain)
            .lineLimit(1...6)
            .focused($inputFocused)
            .disabled(!availability.isAvailable)
            .onSubmit(send)

            Button {
                if chat.isGenerating { chat.stop() } else { send() }
            } label: {
                Image(systemName: chat.isGenerating ? "stop.fill" : "arrow.up")
                    .fontWeight(.semibold)
                    .contentTransition(.symbolEffect(.replace))
            }
            .adaptiveGlassButtonStyle(prominent: true)
            .buttonBorderShape(.circle)
            .help(L(chat.isGenerating ? "ai.stop" : "ai.send"))
            .disabled(!chat.isGenerating && (!availability.isAvailable || isDraftEmpty))
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .adaptiveGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(10)
    }

    private var isDraftEmpty: Bool {
        chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard !chat.isGenerating, availability.isAvailable, !isDraftEmpty else { return }
        chat.syncContext(workspace: workspace, settings: settings)
        scroll.scrollTo(edge: .bottom)
        Task { await chat.send() }
    }

    private func ask(_ task: AITask, promptKey: String, displayKey: String) {
        guard !chat.isGenerating, availability.isAvailable else { return }
        chat.syncContext(workspace: workspace, settings: settings)
        Task { await chat.ask(task, question: L(dynamic: promptKey), display: L(dynamic: displayKey)) }
    }

    // MARK: État vide

    @ViewBuilder
    private var emptyState: some View {
        if case .unavailable(let reasonKey) = availability {
            ContentUnavailableView {
                Label { Text(l: "ai.unavailable.title") } icon: { Image(systemName: "exclamationmark.triangle") }
            } description: {
                Text(L(dynamic: reasonKey))
            }
        } else {
            VStack(spacing: 14) {
                ContentUnavailableView {
                    Label { Text(l: "ai.empty.title") } icon: { Image(systemName: "bubble.left.and.text.bubble.right") }
                } description: {
                    Text(l: "ai.empty.message")
                }
                .fixedSize(horizontal: false, vertical: true)

                if workspace.selected != nil {
                    VStack(spacing: 8) {
                        SuggestionButton(systemImage: "text.magnifyingglass", titleKey: "ai.suggest.explain") {
                            ask(.explain, promptKey: "ai.suggest.explain.prompt", displayKey: "ai.suggest.explain")
                        }
                        SuggestionButton(systemImage: "wand.and.stars", titleKey: "ai.suggest.improve") {
                            ask(.improve, promptKey: "ai.suggest.improve.prompt", displayKey: "ai.suggest.improve")
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }
}

// MARK: - Contexte de l'éditeur

extension AIChatModel {
    /// Copie le fichier actif, le curseur, le niveau et la langue avant une demande.
    func syncContext(workspace: WorkspaceSession, settings: AppSettings) {
        let document = workspace.selected
        codeFileName = document?.name ?? ""
        codeContext = document?.text ?? ""
        let language = SyntaxLanguage(fileName: codeFileName)
        codeLanguage = language == .plain ? "" : language.rawValue
        cursorLine = document == nil ? nil : workspace.cursorLine
        projectRoot = workspace.projectRoot
        level = AILevel(rawValue: settings.values.experienceLevel.rawValue) ?? .beginner
        languageCode = Bundle.module.preferredLocalizations.first ?? "fr"
    }
}

// MARK: - Messages

private struct MessageRow: View {
    let message: AIChatModel.Message

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 32)
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        case .assistant where message.isError:
            Label {
                Text(message.text).textSelection(.enabled)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .assistant:
            if message.text.isEmpty && message.isStreaming {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(l: "ai.thinking").foregroundStyle(.secondary)
                }
            } else {
                AssistantReply(text: message.text)
            }
        case .system:
            Text(message.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct AssistantReply: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(CodeBlock.segments(in: text).enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .prose(let prose):
                    Text(Self.markdown(prose))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .code(let block):
                    CodeBlockView(block: block)
                }
            }
        }
    }

    /// Gras, italique, `code` et liens ; les retours à la ligne sont gardés.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}

private struct CodeBlockView: View {
    let block: CodeBlock
    @ViewState private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: block.language.isEmpty ? "code" : block.language)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(block.code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label {
                        Text(l: copied ? "ai.copied" : "ai.copy")
                    } icon: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .font(.caption)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            Divider()

            ScrollView(.horizontal) {
                Text(verbatim: block.code)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(10)
            }
        }
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

/// Débit de génération, mis à jour deux fois par seconde.
private struct GenerationStatus: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                if let rate = TokenRateMeter.shared.rate() {
                    Text(L("ai.rate \(Int(rate.rounded()))"))
                        .monospacedDigit()
                } else {
                    Text(l: "ai.thinking")
                }
                Spacer()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct SuggestionButton: View {
    let systemImage: String
    let titleKey: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label { Text(L(dynamic: titleKey)) } icon: { Image(systemName: systemImage) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .adaptiveGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
    }
}

private struct ProviderChip: View {
    let availability: AIAvailability
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(availability.isAvailable ? Palette.live : .orange).frame(width: 7, height: 7)
            Text(verbatim: name).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .adaptiveGlass(in: Capsule())
        .help(helpText)
    }

    private var helpText: String {
        switch availability {
        case .available: L("ai.status.available")
        case .unavailable(let reasonKey): L(dynamic: reasonKey)
        }
    }
}
