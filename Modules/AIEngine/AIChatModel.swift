public import Foundation
public import Observation

/// Conversation avec l'IA locale, en flux.
///
/// Chaque envoi construit une demande autonome (consignes, historique résumé, code)
/// qui tient dans la fenêtre de contexte du modèle : voir `PromptBuilder`.
@MainActor
@Observable
public final class AIChatModel {
    public enum Role: Equatable, Sendable { case user, assistant, system }

    /// Ce qu'une réponse propose de modifier dans l'éditeur.
    public struct EditTarget: Equatable, Sendable {
        /// Document de l'éditeur visé (onglet), s'il est connu.
        public var documentID: UUID?
        public var fileName: String
        /// Texte du fichier au moment de la demande.
        public var originalText: String
        /// Lignes envoyées à l'IA ; `nil` = tout le fichier.
        public var lines: ClosedRange<Int>?

        public init(documentID: UUID? = nil, fileName: String, originalText: String, lines: ClosedRange<Int>? = nil) {
            self.documentID = documentID
            self.fileName = fileName
            self.originalText = originalText
            self.lines = lines
        }

        /// Partie du fichier que la proposition remplace (pour le diff).
        public var excerpt: String {
            CodePatch.original(of: originalText, lines: lines)
        }

        /// Texte du fichier une fois `code` appliqué à `current` (le texte actuel de l'éditeur),
        /// ou `nil` si le fichier a trop changé depuis la demande pour appliquer sans risque.
        public func applying(_ code: String, to current: String) -> String? {
            if current == originalText {
                return CodePatch.apply(replacement: code, to: current, lines: lines)
            }
            // Fichier modifié entre-temps : on remplace l'extrait d'origine s'il est encore là, une seule fois.
            guard lines != nil else { return nil }
            let old = excerpt
            guard !old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let range = current.range(of: old),
                  current.range(of: old, range: range.upperBound..<current.endIndex) == nil
            else { return nil }
            var cleaned = code
            while cleaned.hasSuffix("\n") { cleaned.removeLast() }
            var result = current
            result.replaceSubrange(range, with: cleaned)
            return result
        }
    }

    /// Ce que l'utilisateur a fait d'une proposition de code.
    public enum Resolution: Equatable, Sendable { case applied, rejected }

    public struct Message: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let role: Role
        public var text: String
        /// Tâche demandée (pour les messages de l'utilisateur et leurs réponses).
        public var task: AITask
        /// Réponse en cours d'écriture.
        public var isStreaming: Bool
        /// Message d'erreur (affiché autrement, jamais renvoyé au modèle).
        public var isError: Bool
        /// Pour une réponse qui modifie le code : ce qu'elle remplace.
        public var editTarget: EditTarget?
        /// Proposition traitée (le diff n'est plus affiché).
        public var resolution: Resolution?

        public init(
            id: UUID = UUID(),
            role: Role,
            text: String,
            task: AITask = .chat,
            isStreaming: Bool = false,
            isError: Bool = false,
            editTarget: EditTarget? = nil
        ) {
            self.id = id
            self.role = role
            self.text = text
            self.task = task
            self.isStreaming = isStreaming
            self.isError = isError
            self.editTarget = editTarget
        }

        /// Premier bloc de code de la réponse (la proposition), s'il y en a un.
        public var proposedCode: String? {
            CodeBlock.extract(from: text).first?.code
        }

        /// Proposition encore en attente (cible et code), s'il y en a une.
        public var pendingProposal: (target: EditTarget, code: String)? {
            guard !isStreaming, !isError, resolution == nil,
                  let target = editTarget, let code = proposedCode else { return nil }
            return (target, code)
        }
    }

    public private(set) var messages: [Message] = []
    public var draft: String = ""
    public private(set) var isGenerating: Bool = false
    /// Mode « code » : les envois demandent une modification du fichier actif.
    public var codingMode: Bool = false

    // Contexte de l'éditeur, mis à jour par l'interface.
    public var codeContext: String = ""
    public var codeFileName: String = ""
    /// Onglet d'où vient `codeContext` (pour appliquer une proposition au bon document).
    public var codeDocumentID: UUID?
    public var codeLanguage: String = ""
    public var cursorLine: Int?
    public var selectedLines: ClosedRange<Int>?
    public var errorOutput: String?
    /// Dossier du projet : l'IA peut y lire des fichiers (jamais en dehors).
    public var projectRoot: URL?

    // Réglages.
    public var level: AILevel = .beginner
    public var languageCode: String = "fr"
    /// Créativité imposée par l'utilisateur ; `nil` = chaque tâche choisit.
    public var temperature: Double?
    /// Consigne ajoutée à chaque demande (vide = aucune).
    public var customInstructions: String = ""

    /// Moteur principal (Apple Intelligence, modèle local…). Changer avec `use(_:)`.
    public private(set) var provider: any AIProvider
    /// Moteurs choisis pour certains usages ; absent = moteur principal.
    private var overrides: [AIUse: any AIProvider] = [:]
    private var generation: Task<Void, Never>?
    private var generatingUse: AIUse?

    public init(provider: any AIProvider = AppleIntelligenceProvider()) {
        self.provider = provider
    }

    /// Change de moteur principal. Une réponse en cours est arrêtée ; la conversation est gardée.
    public func use(_ provider: any AIProvider) {
        guard !Self.same(provider, self.provider) else { return }
        stop()
        self.provider = provider
    }

    /// Choisit le moteur d'un usage ; `nil` = le moteur principal.
    public func use(_ provider: (any AIProvider)?, for use: AIUse) {
        guard use != .chat else {
            if let provider { self.use(provider) }
            return
        }
        switch (provider, overrides[use]) {
        case (nil, nil): return
        case (let new?, let old?) where Self.same(new, old): return
        default: break
        }
        if isGenerating, generatingUse == use { stop() }
        overrides[use] = provider
    }

    /// Moteur qui répond pour cet usage.
    public func provider(for use: AIUse) -> any AIProvider {
        overrides[use] ?? provider
    }

    /// Tous les moteurs en service (principal d'abord, sans doublons).
    public var activeProviders: [any AIProvider] {
        var result: [any AIProvider] = [provider]
        for use in AIUse.allCases {
            guard let other = overrides[use], !result.contains(where: { Self.same($0, other) }) else { continue }
            result.append(other)
        }
        return result
    }

    private static func same(_ a: any AIProvider, _ b: any AIProvider) -> Bool {
        a.id == b.id && a.contextSize == b.contextSize
    }

    public var availability: AIAvailability { provider.availability() }
    public var isAvailable: Bool { availability.isAvailable }

    /// Envoie le brouillon (question libre, ou demande de code en mode code).
    public func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        draft = ""
        await ask(codingMode ? .writeCode : .chat, question: text)
    }

    /// Lance une tâche précise (expliquer, corriger…) sur le code de l'éditeur.
    public func ask(_ task: AITask, question: String, display: String? = nil) async {
        guard !isGenerating else { return }
        let history = conversationHistory()
        messages.append(Message(role: .user, text: display ?? question, task: task))

        let code = currentCode(for: task)
        let provider = provider(for: task.use)
        let builder = PromptBuilder(
            contextSize: provider.contextSize,
            responseReserve: task.editsCode ? 1400 : 1000,
            level: level,
            languageCode: languageCode,
            customInstructions: customInstructions
        )
        let plan = builder.plan(task: task, question: question, code: code, history: history, projectRoot: projectRoot)

        var target: EditTarget?
        if task.editsCode {
            target = EditTarget(
                documentID: codeDocumentID,
                fileName: codeFileName,
                originalText: codeContext,
                lines: plan.sentWholeFile ? nil : plan.codeLines
            )
        }
        let reply = Message(role: .assistant, text: "", task: task, isStreaming: true, editTarget: target)
        messages.append(reply)
        let replyID = reply.id

        isGenerating = true
        generatingUse = task.use
        var adjusted = plan.request
        if let temperature { adjusted.temperature = temperature }
        let request = adjusted
        let french = languageCode.hasPrefix("fr")
        let task = Task { @MainActor [weak self] in
            do {
                for try await text in provider.stream(request) {
                    self?.update(replyID) { $0.text = text }
                }
            } catch {
                self?.update(replyID) { message in
                    message.isError = true
                    message.editTarget = nil
                    message.text = AIChatModel.describe(error, french: french)
                }
            }
        }
        generation = task
        await task.value
        finish(replyID)
    }

    /// Suggestion d'autocomplétion inline (suite de la ligne courante), nil si rien.
    /// N'utilise pas la conversation et ne gêne pas une réponse en cours.
    public func inlineSuggestion(before: String, after: String, fileName: String) async -> String? {
        let provider = provider(for: .completion)
        guard provider.availability().isAvailable, !isGenerating else { return nil }
        let request = InlineCompletion.request(before: before, after: after, fileName: fileName)
        guard let response = try? await provider.respond(request), !Task.isCancelled else { return nil }
        return InlineCompletion.clean(response, before: before, after: after)
    }

    /// Arrête la réponse en cours (le texte déjà écrit est gardé).
    public func stop() {
        generation?.cancel()
    }

    /// Efface la conversation.
    public func reset() {
        stop()
        messages.removeAll()
    }

    /// Marque une proposition comme traitée (appliquée ou refusée).
    public func resolveProposal(_ id: Message.ID, as resolution: Resolution) {
        update(id) { message in
            guard message.editTarget != nil else { return }
            message.editTarget = nil
            message.resolution = resolution
        }
    }


    // MARK: - Interne

    private func update(_ id: Message.ID, _ change: (inout Message) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func finish(_ id: Message.ID) {
        update(id) { message in
            message.isStreaming = false
            if message.text.isEmpty && !message.isError {
                message.text = "…"
            }
            // Pas de bloc de code : rien à appliquer.
            if message.editTarget != nil && message.proposedCode == nil {
                message.editTarget = nil
            }
        }
        generation = nil
        generatingUse = nil
        isGenerating = false
    }

    private func conversationHistory() -> [AITurn] {
        messages.compactMap { message in
            guard !message.isError, !message.text.isEmpty else { return nil }
            switch message.role {
            case .user: return AITurn(.user, message.text)
            case .assistant: return AITurn(.assistant, message.text)
            case .system: return nil
            }
        }
    }

    private func currentCode(for task: AITask) -> AICodeContext? {
        guard !codeContext.isEmpty else { return nil }
        return AICodeContext(
            fileName: codeFileName.isEmpty ? "main" : codeFileName,
            language: codeLanguage,
            text: codeContext,
            cursorLine: cursorLine,
            focusLines: selectedLines,
            errorOutput: task == .fixError || task == .lesson ? errorOutput : nil
        )
    }

    static func describe(_ error: any Error, french: Bool) -> String {
        switch error as? AIProviderError {
        case .unavailable:
            return french ? "Apple Intelligence n'est pas disponible sur ce Mac pour le moment."
                : "Apple Intelligence is not available on this Mac right now."
        case .contextTooLarge:
            return french ? "La demande est trop longue pour le modèle. Sélectionnez moins de code ou effacez la conversation."
                : "The request is too long for the model. Select less code or clear the conversation."
        case .refused:
            return french ? "Le modèle a refusé de répondre à cette demande."
                : "The model declined to answer this request."
        case .unsupportedLanguage:
            return french ? "Cette langue n'est pas prise en charge par le modèle."
                : "This language is not supported by the model."
        case .other(let message):
            return (french ? "Erreur : " : "Error: ") + message
        case nil:
            return (french ? "Erreur : " : "Error: ") + error.localizedDescription
        }
    }
}
