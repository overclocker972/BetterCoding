import Foundation
import Testing
@testable import AIEngine

/// Faux moteur qui envoie une réponse morceau par morceau (texte cumulé), puis peut échouer.
private final class ScriptedProvider: AIProvider {
    struct Failure: Error {}
    let id = "script"
    let displayName = "script"
    let contextSize = 8192
    let steps: [String]
    let fails: Bool

    init(_ reply: String, fails: Bool = false) {
        // Une étape par caractère de saut de ligne, comme un vrai flux.
        var steps: [String] = []
        var text = ""
        for character in reply {
            text.append(character)
            if character == "\n" { steps.append(text) }
        }
        if steps.last != reply { steps.append(reply) }
        self.steps = steps
        self.fails = fails
    }

    func availability() -> AIAvailability { .available }

    func stream(_ request: AIRequest) -> AsyncThrowingStream<String, any Error> {
        let steps = steps
        let fails = fails
        return AsyncThrowingStream { continuation in
            for step in steps { continuation.yield(step) }
            continuation.finish(throwing: fails ? Failure() : nil)
        }
    }
}

/// Faux éditeur : un seul fichier en mémoire.
@MainActor
private final class FakeEditor {
    var text: String
    var writes: [String] = []
    /// Simule l'utilisateur qui tape après la n-ième écriture de l'IA.
    var userTypesAfterWrite: Int?

    init(_ text: String) { self.text = text }

    var bridge: AIChatModel.EditorBridge {
        AIChatModel.EditorBridge(
            read: { [unowned self] _ in self.text },
            write: { [unowned self] _, text, _ in
                self.text = text
                self.writes.append(text)
                if self.writes.count == self.userTypesAfterWrite { self.text += "// moi\n" }
            }
        )
    }
}

@Suite("L'IA écrit directement dans l'éditeur")
@MainActor
struct DirectWriteTests {
    static let original = "let a = 1\nprint(a)\n"
    static let reply = "Voici :\n```swift\nlet a = 2\nlet b = 3\nprint(a + b)\n```\nC'est fait."
    static let expected = "let a = 2\nlet b = 3\nprint(a + b)\n"

    private func chat(_ provider: any AIProvider, editor: FakeEditor) -> AIChatModel {
        let chat = AIChatModel(provider: provider)
        chat.codeContext = Self.original
        chat.codeFileName = "main.swift"
        chat.editor = editor.bridge
        return chat
    }

    @Test func writesLineByLineThenMarksApplied() async throws {
        let editor = FakeEditor(Self.original)
        let chat = chat(ScriptedProvider(Self.reply), editor: editor)
        await chat.ask(.writeCode, question: "Ajoute b")

        let message = try #require(chat.messages.last)
        #expect(editor.text == Self.expected)
        #expect(editor.writes.count >= 3)           // une ligne après l'autre
        #expect(editor.writes.first == "let a = 2\n")
        #expect(message.resolution == .applied)
        #expect(message.pendingProposal == nil)
        #expect(message.directWrite?.written == Self.expected)
        #expect(chat.canUndoDirectWrite(message.id))
    }

    @Test func undoRestoresTheOriginal() async throws {
        let editor = FakeEditor(Self.original)
        let chat = chat(ScriptedProvider(Self.reply), editor: editor)
        await chat.ask(.writeCode, question: "Ajoute b")
        let id = try #require(chat.messages.last?.id)

        #expect(chat.undoDirectWrite(id))
        #expect(editor.text == Self.original)
        #expect(chat.messages.last?.directWrite?.undone == true)
        #expect(chat.messages.last?.resolution == .rejected)
        #expect(!chat.canUndoDirectWrite(id))
    }

    @Test func undoIsRefusedOnceTheUserEditedTheFile() async throws {
        let editor = FakeEditor(Self.original)
        let chat = chat(ScriptedProvider(Self.reply), editor: editor)
        await chat.ask(.writeCode, question: "Ajoute b")
        let id = try #require(chat.messages.last?.id)

        editor.text += "// à moi\n"
        #expect(!chat.canUndoDirectWrite(id))
        #expect(!chat.undoDirectWrite(id))
        #expect(editor.text.hasSuffix("// à moi\n"))
    }

    @Test func userTypingStopsTheWritingAndKeepsTheProposal() async throws {
        let editor = FakeEditor(Self.original)
        editor.userTypesAfterWrite = 1
        let chat = chat(ScriptedProvider(Self.reply), editor: editor)
        await chat.ask(.writeCode, question: "Ajoute b")

        let message = try #require(chat.messages.last)
        #expect(editor.writes.count == 1)
        #expect(editor.text == "let a = 2\n// moi\n")   // le texte de l'utilisateur est gardé
        #expect(message.directWrite?.interrupted == true)
        #expect(message.resolution == nil)
        #expect(message.pendingProposal?.code == "let a = 2\nlet b = 3\nprint(a + b)")
    }

    @Test func errorRestoresTheOriginal() async throws {
        let editor = FakeEditor(Self.original)
        let chat = chat(ScriptedProvider(Self.reply, fails: true), editor: editor)
        await chat.ask(.writeCode, question: "Ajoute b")

        let message = try #require(chat.messages.last)
        #expect(!editor.writes.isEmpty)
        #expect(editor.text == Self.original)
        #expect(message.isError)
        #expect(message.directWrite == nil)
    }

    @Test func disabledSettingKeepsTheProposalCard() async throws {
        let editor = FakeEditor(Self.original)
        let chat = chat(ScriptedProvider(Self.reply), editor: editor)
        chat.writesDirectly = false
        await chat.ask(.writeCode, question: "Ajoute b")

        let message = try #require(chat.messages.last)
        #expect(editor.writes.isEmpty)
        #expect(editor.text == Self.original)
        #expect(message.pendingProposal != nil)
    }

    @Test func resetDuringNothingLeavesTheFileAlone() async {
        let editor = FakeEditor(Self.original)
        let chat = chat(ScriptedProvider(Self.reply), editor: editor)
        await chat.ask(.writeCode, question: "Ajoute b")
        chat.reset()
        #expect(editor.text == Self.expected)       // une écriture finie n'est pas effacée
        #expect(chat.messages.isEmpty)
    }
}
