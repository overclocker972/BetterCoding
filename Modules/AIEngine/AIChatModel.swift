public import Foundation
public import Observation
import FoundationModels

/// Conversation minimale avec le modèle sur appareil d'Apple Intelligence.
@MainActor
@Observable
public final class AIChatModel {
    public enum Role: Equatable, Sendable { case user, assistant }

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

    private var session: LanguageModelSession?

    public init() {}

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

        do {
            if session == nil { session = LanguageModelSession() }
            let response = try await session!.respond(to: text)
            messages.append(Message(role: .assistant, text: response.content))
        } catch {
            messages.append(Message(role: .assistant, text: "Erreur : \(error.localizedDescription)"))
        }
    }

    public func reset() {
        session = nil
        messages.removeAll()
    }
}
