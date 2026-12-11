import Testing
@testable import AIEngine

@MainActor
struct ProposalTests {
    typealias Target = AIChatModel.EditTarget

    @Test func appliesWholeFileWhenUnchanged() {
        let target = Target(fileName: "a.py", originalText: "print(1)\n")
        #expect(target.applying("print(2)\n\n", to: "print(1)\n") == "print(2)\n")
    }

    @Test func refusesWholeFileWhenChanged() {
        let target = Target(fileName: "a.py", originalText: "print(1)\n")
        #expect(target.applying("print(2)", to: "print(1)\nx = 3\n") == nil)
    }

    @Test func appliesLineRange() {
        let target = Target(fileName: "a.py", originalText: "a\nb\nc\nd\n", lines: 2...3)
        #expect(target.excerpt == "b\nc")
        #expect(target.applying("B\nC", to: "a\nb\nc\nd\n") == "a\nB\nC\nd\n")
    }

    @Test func followsExcerptAfterEditsElsewhere() {
        let target = Target(fileName: "a.py", originalText: "a\nb\nc\nd\n", lines: 2...3)
        #expect(target.applying("B\nC\n", to: "# titre\na\nb\nc\nd\n") == "# titre\na\nB\nC\nd\n")
    }

    @Test func refusesAmbiguousOrMissingExcerpt() {
        let target = Target(fileName: "a.py", originalText: "a\nb\nc\n", lines: 2...2)
        #expect(target.applying("B", to: "b\na\nb\n") == nil)
        #expect(target.applying("B", to: "a\nx\nc\n") == nil)
    }

    @Test func pendingProposalNeedsCodeAndNoResolution() {
        var message = AIChatModel.Message(
            role: .assistant,
            text: "Voici :\n```python\nprint(2)\n```",
            task: .writeCode,
            editTarget: Target(fileName: "a.py", originalText: "print(1)\n")
        )
        #expect(message.pendingProposal?.code == "print(2)")
        message.resolution = .applied
        #expect(message.pendingProposal == nil)
    }
}
