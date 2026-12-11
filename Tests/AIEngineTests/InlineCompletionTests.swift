import Testing
@testable import AIEngine

@Suite("Autocomplétion inline")
struct InlineCompletionTests {
    @Test func keepsOnlyTheRestOfTheLine() {
        #expect(InlineCompletion.clean("range(10):\n    print(i)", before: "for i in ") == "range(10):")
    }

    @Test func removesRepeatedLineAndFences() {
        let response = "```python\nfor i in range(10):\n```"
        #expect(InlineCompletion.clean(response, before: "x = 1\nfor i in ") == "range(10):")
    }

    @Test func removesPartialOverlap() {
        #expect(InlineCompletion.clean("print(\"bonjour\")", before: "    pri") == "nt(\"bonjour\")")
    }

    @Test func noDoubleSpace() {
        #expect(InlineCompletion.clean("  = 3", before: "total ") == "= 3")
    }

    @Test func emptyOrAlreadyWritten() {
        #expect(InlineCompletion.clean("   \n\n", before: "x = ") == nil)
        #expect(InlineCompletion.clean("```\n```", before: "x = ") == nil)
        #expect(InlineCompletion.clean("42", before: "x = ", after: "42\ny = 1") == nil)
    }

    @Test func requestKeepsContextShort() {
        let before = (1...200).map { "ligne \($0)" }.joined(separator: "\n")
        let request = InlineCompletion.request(before: before, after: "fin", fileName: "main.py")
        #expect(request.prompt.contains("ligne 200<CURSOR>"))
        #expect(!request.prompt.contains("ligne 100\n"))
        #expect(request.temperature == 0)
        #expect(request.maximumResponseTokens == 48)
    }
}
