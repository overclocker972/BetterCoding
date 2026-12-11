import Foundation
import Synchronization
import Testing
@testable import AIEngine

/// Faux moteur qui garde les demandes reçues.
private final class RecordingProvider: AIProvider {
    let id: String
    let displayName: String
    let contextSize: Int
    private let requests = Mutex<[AIRequest]>([])

    init(_ id: String, contextSize: Int = 4096) {
        self.id = id
        self.displayName = id
        self.contextSize = contextSize
    }

    var received: [AIRequest] { requests.withLock { $0 } }

    func availability() -> AIAvailability { .available }

    func stream(_ request: AIRequest) -> AsyncThrowingStream<String, any Error> {
        requests.withLock { $0.append(request) }
        return AsyncThrowingStream { continuation in
            continuation.yield("ok")
            continuation.finish()
        }
    }
}

@Suite("Réglages de l'IA et modèle par usage")
@MainActor
struct ProviderUseTests {
    @Test func tasksMapToUses() {
        #expect(AITask.fixError.use == .debugging)
        #expect(AITask.lesson.use == .lessons)
        #expect(AITask.chat.use == .chat)
        #expect(AITask.writeCode.use == .chat)
        #expect(AITask.explain.use == .chat)
    }

    @Test func customInstructionIsAddedToEveryTask() {
        let builder = PromptBuilder(languageCode: "fr", customInstructions: "  Réponds en rimes.  ")
        for task in AITask.allCases {
            #expect(builder.instructions(for: task).contains("Réponds en rimes."))
        }
        let empty = PromptBuilder(languageCode: "fr", customInstructions: "   ")
        #expect(!empty.instructions(for: .chat).contains("Consigne de l'utilisateur"))
    }

    @Test func overridesFallBackToMainProvider() {
        let main = RecordingProvider("principal")
        let fast = RecordingProvider("rapide")
        let chat = AIChatModel(provider: main)
        #expect(chat.provider(for: .completion).id == "principal")

        chat.use(fast, for: .completion)
        #expect(chat.provider(for: .completion).id == "rapide")
        #expect(chat.provider(for: .debugging).id == "principal")
        #expect(chat.activeProviders.map(\.id) == ["principal", "rapide"])

        chat.use(nil, for: .completion)
        #expect(chat.provider(for: .completion).id == "principal")
        #expect(chat.activeProviders.map(\.id) == ["principal"])
    }

    @Test func askUsesTheProviderOfTheTaskAndTheChosenTemperature() async {
        let main = RecordingProvider("principal")
        let debugger = RecordingProvider("debogage")
        let chat = AIChatModel(provider: main)
        chat.use(debugger, for: .debugging)

        await chat.ask(.chat, question: "Bonjour")
        #expect(main.received.count == 1)
        #expect(main.received.first?.temperature == 0.5)

        chat.temperature = 0.9
        chat.customInstructions = "Sois bref."
        await chat.ask(.fixError, question: "Pourquoi ça plante ?")
        #expect(debugger.received.count == 1)
        #expect(debugger.received.first?.temperature == 0.9)
        #expect(debugger.received.first?.instructions.contains("Sois bref.") == true)
        #expect(main.received.count == 1)
    }

    @Test func changingContextSizeReplacesProvider() {
        let chat = AIChatModel(provider: RecordingProvider("modele", contextSize: 4096))
        chat.use(RecordingProvider("modele", contextSize: 8192))
        #expect(chat.provider.contextSize == 8192)
    }
}
