public import Foundation
public import Observation
import FoundationModels

@MainActor
@Observable
public final class AIChatModel {
    public enum Role: Equatable, Sendable { case user, assistant, system }

    public struct Message: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let role: Role
        public var text: String
        public init(id: UUID = UUID(), role: Role, text: String) {
            self.id = id
            self.role = role
            self.text = text
        }
    }

    public private(set) var messages: [Message] = []
    public var draft: String = ""
    public private(set) var isGenerating: Bool = false
    public var codingMode: Bool = false
    /// Contenu du fichier actuellement édité (contexte pour l'IA).
    public var codeContext: String = ""
    public var codeFileName: String = ""

    private var session: LanguageModelSession?
    private var sessionCodingMode: Bool?
    private var sessionContext: String = ""
    private let actionsText: String
    private let lessonsText: String

    public init() {
        self.actionsText = Self.loadActionsText()
        self.lessonsText = Self.loadLessonsText()
    }

    public var isAvailable: Bool {
        AppleIntelligenceStatus.current() == .available
    }

    public func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }
        draft = ""
        messages.append(Message(role: .user, text: text))
        isGenerating = true
        defer { isGenerating = false }

        await runTurn(prompt: text)
    }

    public func reset() {
        session = nil
        sessionCodingMode = nil
        messages.removeAll()
    }

    // MARK: - Tour de conversation

    private func runTurn(prompt: String) async {
        do {
            let session = ensureSession()
            let response = try await session.respond(to: prompt)
            var reply = response.content

            // Exécution d'une action si le modèle en demande une.
            if let action = Self.parseAction(reply) {
                let result = execute(action: action.name, args: action.args)
                messages.append(Message(role: .assistant, text: reply))
                messages.append(Message(role: .system, text: "Résultat de \(action.name) :\n\(result)"))
                let followup = "Voici le résultat de l'action \(action.name) :\n\(result)\nFormule maintenant la réponse finale pour l'utilisateur."
                let finalResponse = try await session.respond(to: followup)
                reply = finalResponse.content
            }

            messages.append(Message(role: .assistant, text: reply))
        } catch {
            messages.append(Message(role: .assistant, text: "Erreur : \(error.localizedDescription)"))
        }
    }

    private func ensureSession() -> LanguageModelSession {
        let contextKey = codeFileName + "\n" + codeContext
        if let session, sessionCodingMode == codingMode, sessionContext == contextKey {
            return session
        }
        let instructions = Self.instructions(coding: codingMode, actions: actionsText, lessons: lessonsText, fileName: codeFileName, code: codeContext)
        let newSession = LanguageModelSession(instructions: instructions)
        session = newSession
        sessionCodingMode = codingMode
        sessionContext = contextKey
        return newSession
    }

    // MARK: - Actions

    private func execute(action: String, args: [String: Any]) -> String {
        switch action {
        case "read_file":
            let path = (args["path"] as? String) ?? ""
            let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: path)
            return (try? String(contentsOf: url, encoding: .utf8)) ?? "Fichier introuvable : \(path)"
        case "list_files":
            let directory = (args["directory"] as? String) ?? ""
            let base = FileManager.default.currentDirectoryPath
            let dir = directory.isEmpty ? base : URL(fileURLWithPath: base).appending(path: directory).path
            let items = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            return items.isEmpty ? "(dossier vide ou introuvable)" : items.joined(separator: "\n")
        case "explain_code":
            let code = (args["code"] as? String) ?? ""
            return "Code reçu (\(code.count) caractères)."
        case "write_file":
            let path = (args["path"] as? String) ?? ""
            return "Proposition d'écriture pour \(path) (non appliquée automatiquement)."
        default:
            return "Action inconnue : \(action)"
        }
    }

    // MARK: - Parsing

    private static func parseAction(_ text: String) -> (name: String, args: [String: Any])? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}") else { return nil }
        let json = String(text[start...end])
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = obj["action"] as? String else { return nil }
        let args = obj["args"] as? [String: Any] ?? [:]
        return (name, args)
    }

    // MARK: - Instructions & actions

    private static func instructions(coding: Bool, actions: String, lessons: String, fileName: String, code: String) -> String {
        let base = coding
            ? "Tu es un assistant spécialisé en développement logiciel. Tu aides à écrire, expliquer, refactoriser et déboguer du code. Réponds de façon concise et technique."
            : "Tu es un assistant pour l'IDE BetterCoding. Réponds de façon utile et concise."
        var text = base
        if coding {
            text += "\n\n" + lessons
        }
        if !fileName.isEmpty || !code.isEmpty {
            text += "\n\nFichier actif : \(fileName)\nCode actuel :\n```\n\(code)\n```\n"
        }
        text += "\n\nActions disponibles (utilise un bloc JSON si nécessaire) :\n" + actions
        return text
    }

    private static func loadActionsText() -> String {
        if let url = Bundle.module.url(forResource: "ai_actions", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "{}"
    }

    private static func loadLessonsText() -> String {
        if let url = Bundle.module.url(forResource: "coding_lessons", withExtension: "txt"),
           let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return ""
    }
}
