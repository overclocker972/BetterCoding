import SwiftUI
import AppKit
import Core
import DesignSystem
import SettingsStore
import AIEngine

/// Panneau de conversation IA (côté droit) : réponses en flux, blocs de code, arrêt.
///
/// Le moteur est celui choisi dans les réglages : Apple Intelligence, un modèle local ou ton propre LLM.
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
                    ConversationHistoryMenu()
                    Button {
                        chat.newConversation()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .buttonStyle(.borderless)
                    .help(L("ai.newConversation"))
                    .disabled(chat.messages.isEmpty || chat.isGenerating)
                    Button {
                        chat.deleteConversation(chat.conversationID)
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
                        SuggestionButton(systemImage: "graduationcap", titleKey: "ai.suggest.lesson") {
                            ask(.lesson, promptKey: "ai.suggest.lesson.prompt", displayKey: "ai.suggest.lesson")
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }
}

// MARK: - Historique des conversations

/// Menu des conversations enregistrées du projet : rouvrir ou supprimer.
private struct ConversationHistoryMenu: View {
    @Environment(AIChatModel.self) private var chat

    var body: some View {
        Menu {
            if chat.savedConversations.isEmpty {
                Text(l: "ai.history.empty")
            } else {
                Section(L("ai.history.title")) {
                    ForEach(chat.savedConversations) { conversation in
                        Button {
                            chat.openConversation(conversation.id)
                        } label: {
                            if conversation.id == chat.conversationID {
                                Label(conversation.title, systemImage: "checkmark")
                            } else {
                                Text(verbatim: conversation.title)
                            }
                            Text(verbatim: conversation.updated.formatted(.relative(presentation: .named)))
                        }
                        .disabled(chat.isGenerating)
                    }
                }
                Divider()
                Menu(L("ai.history.delete")) {
                    ForEach(chat.savedConversations) { conversation in
                        Button(role: .destructive) {
                            chat.deleteConversation(conversation.id)
                        } label: {
                            Text(verbatim: conversation.title)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("ai.history.help"))
        .onAppear { chat.refreshSavedConversations() }
    }
}

// MARK: - Contexte de l'éditeur

extension AIChatModel {
    /// Copie le fichier actif, le curseur, le niveau et la langue avant une demande.
    func syncContext(workspace: WorkspaceSession, settings: AppSettings) {
        let document = workspace.selected
        codeFileName = document?.name ?? ""
        codeDocumentID = document?.id
        errorOutput = nil
        selectedLines = nil
        codeContext = document?.text ?? ""
        let language = SyntaxLanguage(fileName: codeFileName)
        codeLanguage = language == .plain ? "" : language.rawValue
        cursorLine = document == nil ? nil : workspace.cursorLine
        projectRoot = settings.values.aiReadsProjectFiles ? workspace.projectRoot : nil
        level = AILevel(rawValue: settings.values.experienceLevel.rawValue) ?? .beginner
        languageCode = Bundle.module.preferredLocalizations.first ?? "fr"
        temperature = settings.values.aiCreativity.temperature
        customInstructions = settings.values.aiCustomInstructions
        writesDirectly = settings.values.aiWritesDirectly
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
                VStack(alignment: .leading, spacing: 10) {
                    AssistantReply(text: message.text)
                    if let proposal = message.pendingProposal {
                        ProposalView(messageID: message.id, target: proposal.target, code: proposal.code)
                    } else if let write = message.directWrite {
                        DirectWriteLabel(messageID: message.id, write: write)
                    } else if let resolution = message.resolution {
                        ResolutionLabel(resolution: resolution)
                    }
                }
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

// MARK: - Proposition de code (diff)

/// Diff de la modification proposée, avec Appliquer / Refuser.
private struct ProposalView: View {
    let messageID: AIChatModel.Message.ID
    let target: AIChatModel.EditTarget
    let code: String
    @Environment(AIChatModel.self) private var chat
    @Environment(WorkspaceSession.self) private var workspace
    @ViewState private var diff: LineDiff?
    @ViewState private var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "pencil.and.list.clipboard")
                    .foregroundStyle(.secondary)
                Text(target.fileName.isEmpty ? L("ai.proposal.title") : target.fileName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let lines = target.lines {
                    Text(L("ai.proposal.lines \(lines.lowerBound) \(lines.upperBound)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let diff {
                    Text("+\(diff.addedCount)").foregroundStyle(.green)
                    Text("−\(diff.removedCount)").foregroundStyle(.red)
                }
            }
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.5))

            if let diff {
                if diff.hasChanges {
                    DiffLines(diff: diff)
                } else {
                    Text(l: "ai.proposal.noChange")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(10)
                }
            } else {
                ProgressView().controlSize(.small).padding(10)
            }

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if isStale {
                    Label(L("ai.proposal.stale"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button(L("ai.reject")) {
                        chat.resolveProposal(messageID, as: .rejected)
                    }
                    Button(L("ai.apply"), action: apply)
                        .buttonStyle(.borderedProminent)
                        .disabled(isStale || diff?.hasChanges == false)
                }
                .controlSize(.small)
            }
            .padding(8)
        }
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task(id: code) {
            let old = target.excerpt
            var new = code
            while new.hasSuffix("\n") { new.removeLast() }
            let computed = await Task.detached(priority: .userInitiated) {
                LineDiff(old: old, new: new)
            }.value
            diff = computed
        }
    }

    /// Document visé : l'onglet d'origine, sinon un onglet du même nom.
    private var document: EditorDocument? {
        if let id = target.documentID, let document = workspace.documents.first(where: { $0.id == id }) {
            return document
        }
        return workspace.documents.first { $0.name == target.fileName }
    }

    private func apply() {
        guard let document, let result = target.applying(code, to: document.text) else {
            isStale = true
            return
        }
        workspace.select(document.id)
        workspace.updateText(result, for: document.id)
        if let first = target.lines?.lowerBound {
            workspace.reveal(line: first)
        }
        chat.resolveProposal(messageID, as: .applied)
    }
}

/// Lignes d'un diff : numéros, fond vert (ajout) ou rouge (suppression).
private struct DiffLines: View {
    let diff: LineDiff

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.lines.enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 0) {
                        Text(line.oldNumber.map(String.init) ?? "")
                            .frame(width: 30, alignment: .trailing)
                        Text(line.newNumber.map(String.init) ?? "")
                            .frame(width: 30, alignment: .trailing)
                        Text(Self.marker(line.kind))
                            .frame(width: 18)
                            .foregroundStyle(Self.color(line.kind) ?? .secondary)
                        Text(line.text.isEmpty ? " " : line.text)
                            .foregroundStyle(line.kind == .same ? .secondary : .primary)
                            .fixedSize()
                            .padding(.trailing, 8)
                    }
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Self.color(line.kind)?.opacity(0.14) ?? .clear)
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .padding(.vertical, 4)
        }
        .frame(maxHeight: 280)
    }

    static func marker(_ kind: LineDiff.Kind) -> String {
        switch kind {
        case .same: " "
        case .added: "+"
        case .removed: "−"
        }
    }

    static func color(_ kind: LineDiff.Kind) -> Color? {
        switch kind {
        case .same: nil
        case .added: .green
        case .removed: .red
        }
    }
}

/// L'IA a écrit dans l'éditeur : petit rappel avec un bouton Annuler.
private struct DirectWriteLabel: View {
    let messageID: AIChatModel.Message.ID
    let write: AIChatModel.DirectWrite
    @Environment(AIChatModel.self) private var chat

    var body: some View {
        if write.undone {
            Label(L("ai.undone"), systemImage: "arrow.uturn.backward.circle")
                .foregroundStyle(.secondary)
                .font(.caption)
        } else {
            HStack(spacing: 8) {
                Label(L("ai.written"), systemImage: "pencil.and.outline")
                    .foregroundStyle(.green)
                    .font(.caption)
                Spacer(minLength: 0)
                Button(L("ai.undo")) { chat.undoDirectWrite(messageID) }
                    .controlSize(.small)
                    .disabled(!chat.canUndoDirectWrite(messageID))
            }
        }
    }
}

private struct ResolutionLabel: View {
    let resolution: AIChatModel.Resolution

    var body: some View {
        switch resolution {
        case .applied:
            Label(L("ai.applied"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .rejected:
            Label(L("ai.rejected"), systemImage: "xmark.circle")
                .foregroundStyle(.secondary)
                .font(.caption)
        }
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
