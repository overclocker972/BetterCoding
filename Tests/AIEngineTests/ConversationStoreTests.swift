import Foundation
import Testing
@testable import AIEngine

/// Faux moteur : répond toujours la même phrase.
private final class EchoProvider: AIProvider {
    let id = "echo"
    let displayName = "echo"
    let contextSize = 8192

    func availability() -> AIAvailability { .available }

    func stream(_ request: AIRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield("Réponse")
            continuation.finish()
        }
    }
}

private func temporaryBase() -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "bc-conversations-\(UUID().uuidString)", directoryHint: .isDirectory)
}

@Suite("Historique des conversations : magasin")
struct ConversationStoreTests {
    @Test func eachProjectHasItsOwnStableFolder() {
        let base = temporaryBase()
        let a = ConversationStore.directory(for: URL(filePath: "/tmp/Projet A"), base: base)
        let again = ConversationStore.directory(for: URL(filePath: "/tmp/Projet A/"), base: base)
        let b = ConversationStore.directory(for: URL(filePath: "/autre/Projet A"), base: base)
        let none = ConversationStore.directory(for: nil, base: base)
        #expect(a == again)
        #expect(a != b)
        #expect(a.lastPathComponent.hasPrefix("Projet_A-"))
        #expect(none.lastPathComponent == "_general")
    }

    @Test func saveListLoadDelete() throws {
        let base = temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = ConversationStore(directory: base)
        let old = StoredConversation(
            title: "Ancienne", updated: Date(timeIntervalSinceNow: -3600),
            messages: [.init(id: UUID(), role: "user", text: "Bonjour", task: "chat")]
        )
        let recent = StoredConversation(
            title: "Récente",
            messages: [
                .init(id: UUID(), role: "user", text: "Corrige", task: "fixError"),
                .init(id: UUID(), role: "assistant", text: "```py\nx = 1\n```", task: "fixError", resolution: "applied"),
            ]
        )
        try store.save(old)
        try store.save(recent)
        #expect(store.list().map(\.title) == ["Récente", "Ancienne"])
        #expect(store.latest()?.id == recent.id)
        #expect(store.load(recent.id)?.messages == recent.messages)
        store.delete(recent.id)
        #expect(store.list().map(\.title) == ["Ancienne"])
        #expect(store.load(recent.id) == nil)
    }

    @Test func oldestConversationsArePruned() throws {
        let base = temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = ConversationStore(directory: base, limit: 2)
        for hour in [3.0, 2, 1] {
            try store.save(StoredConversation(
                title: "\(Int(hour))h", updated: Date(timeIntervalSinceNow: -hour * 3600), messages: []
            ))
        }
        #expect(store.list().map(\.title) == ["1h", "2h"])
    }

    @Test func titleIsFirstLineShortened() {
        #expect(StoredConversation.title(from: "  Explique ce code\nsuite") == "Explique ce code")
        let long = StoredConversation.title(from: String(repeating: "a", count: 100))
        #expect(long.count == 60)
        #expect(long.hasSuffix("…"))
    }
}

@MainActor
@Suite("Historique des conversations : reprise")
struct ConversationResumeTests {
    @Test func replyIsSavedAndRestoredPerProject() async throws {
        let base = temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let projectA = ConversationStore(directory: ConversationStore.directory(for: URL(filePath: "/tmp/A"), base: base))
        let projectB = ConversationStore(directory: ConversationStore.directory(for: URL(filePath: "/tmp/B"), base: base))

        let chat = AIChatModel(provider: EchoProvider())
        chat.codingMode = false
        chat.attach(projectA)
        chat.draft = "Qu'est-ce qu'une liste ?"
        await chat.send()
        #expect(chat.savedConversations.map(\.title) == ["Qu'est-ce qu'une liste ?"])
        let firstID = chat.conversationID

        // Autre projet : historique vide.
        chat.attach(projectB)
        #expect(chat.messages.isEmpty)
        #expect(chat.savedConversations.isEmpty)

        // Retour au projet A (ou relance de l'app) : la conversation revient.
        let relaunched = AIChatModel(provider: EchoProvider())
        relaunched.attach(projectA)
        #expect(relaunched.conversationID == firstID)
        #expect(relaunched.messages.map(\.text) == ["Qu'est-ce qu'une liste ?", "Réponse"])
        #expect(relaunched.messages.map(\.role) == [.user, .assistant])
    }

    @Test func newOpenAndDeleteConversations() async throws {
        let base = temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let chat = AIChatModel(provider: EchoProvider())
        chat.codingMode = false
        chat.attach(ConversationStore(directory: base))

        chat.draft = "Première"
        await chat.send()
        let first = chat.conversationID
        chat.newConversation()
        #expect(chat.messages.isEmpty)
        #expect(chat.conversationID != first)

        chat.draft = "Deuxième"
        await chat.send()
        let second = chat.conversationID
        #expect(Set(chat.savedConversations.map(\.id)) == [first, second])

        chat.openConversation(first)
        #expect(chat.messages.first?.text == "Première")
        #expect(chat.conversationID == first)

        chat.deleteConversation(first)
        #expect(chat.messages.isEmpty)
        #expect(chat.savedConversations.map(\.id) == [second])
    }

    @Test func nothingIsSavedWithoutAQuestion() {
        let base = temporaryBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let chat = AIChatModel(provider: EchoProvider())
        chat.attach(ConversationStore(directory: base))
        chat.newConversation()
        #expect(chat.savedConversations.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: base.path(percentEncoded: false)))
    }
}
