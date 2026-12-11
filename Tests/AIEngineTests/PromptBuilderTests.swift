import Foundation
import Testing
@testable import AIEngine

@Suite("Budget des prompts")
struct PromptBuilderTests {
    private func bigFile(lines: Int) -> String {
        (1...lines).map { "valeur_\($0) = calcul(\($0), \($0 * 2))  # commentaire" }.joined(separator: "\n")
    }

    @Test func estimatorGrowsWithText() {
        #expect(TokenEstimator.estimate("") == 0)
        let short = TokenEstimator.estimate("print(1)")
        let long = TokenEstimator.estimate(String(repeating: "print(1)\n", count: 50))
        #expect(short > 0)
        #expect(long > short * 20)
    }

    @Test func smallFileIsSentWhole() {
        let code = AICodeContext(fileName: "main.py", language: "python", text: "a = 1\nprint(a)")
        let excerpt = PromptBuilder.excerpt(of: code, maxTokens: 500, numbered: true)
        #expect(excerpt.isWholeFile)
        #expect(excerpt.lines == 1...2)
        #expect(excerpt.text.contains("1| a = 1"))
    }

    @Test func largeFileIsCenteredOnCursor() {
        let code = AICodeContext(fileName: "main.py", language: "python", text: bigFile(lines: 2000), cursorLine: 1000)
        let excerpt = PromptBuilder.excerpt(of: code, maxTokens: 400, numbered: false)
        #expect(!excerpt.isWholeFile)
        #expect(excerpt.lines.contains(1000))
        #expect(TokenEstimator.estimate(excerpt.text) <= 400)
        #expect(excerpt.text.hasPrefix("valeur_\(excerpt.lines.lowerBound) "))
    }

    @Test func selectionIsKeptInsideBudget() {
        let code = AICodeContext(fileName: "main.py", language: "python", text: bigFile(lines: 500), focusLines: 10...400)
        let excerpt = PromptBuilder.excerpt(of: code, maxTokens: 300, numbered: false)
        #expect(excerpt.lines.lowerBound == 10)
        #expect(excerpt.lines.upperBound < 400)
        #expect(TokenEstimator.estimate(excerpt.text) <= 300)
    }

    @Test func transcriptKeepsMostRecentTurns() {
        let history = (1...40).map { AITurn($0.isMultiple(of: 2) ? .assistant : .user, "message numéro \($0) avec un peu de texte") }
        let text = PromptBuilder.transcript(history, maxTokens: 60, french: true)
        #expect(text.contains("numéro 40"))
        #expect(!text.contains("numéro 1 "))
        #expect(TokenEstimator.estimate(text) <= 60 + 2)
    }

    @Test func truncateAndTail() {
        let text = String(repeating: "abc def ", count: 500)
        #expect(TokenEstimator.estimate(PromptBuilder.truncate(text, maxTokens: 50)) <= 55)
        #expect(PromptBuilder.truncate("court", maxTokens: 50) == "court")
        let error = String(repeating: "ligne\n", count: 300) + "ZeroDivisionError: division by zero"
        let tail = PromptBuilder.tail(error, maxTokens: 40)
        #expect(tail.hasSuffix("ZeroDivisionError: division by zero"))
        #expect(tail.hasPrefix("[…]"))
    }

    @Test(arguments: AITask.allCases)
    func planFitsInContextWindow(task: AITask) {
        let builder = PromptBuilder(contextSize: 4096, responseReserve: 1200)
        let code = AICodeContext(
            fileName: "main.py", language: "python", text: bigFile(lines: 3000),
            cursorLine: 1500, errorOutput: String(repeating: "Traceback line\n", count: 400)
        )
        let history = (1...30).map { AITurn(.user, String(repeating: "question longue ", count: 40) + "\($0)") }
        let plan = builder.plan(task: task, question: String(repeating: "aide-moi ", count: 400), code: code, history: history)
        let used = TokenEstimator.estimate(plan.request.instructions) + TokenEstimator.estimate(plan.request.prompt)
        #expect(used + 1200 <= 4096)
        #expect(plan.request.maximumResponseTokens == 1200)
        #expect(!plan.sentWholeFile)
        #expect(plan.codeLines?.contains(1500) == true)
    }

    @Test func planWithoutCodeContainsQuestion() {
        let plan = PromptBuilder(languageCode: "en").plan(task: .chat, question: "What is a list?")
        #expect(plan.request.prompt.contains("What is a list?"))
        #expect(plan.codeLines == nil)
        #expect(plan.sentWholeFile)
    }

    @Test func lessonsFollowTheLevel() {
        let texts = AILevel.allCases.map { PromptBuilder(level: $0).instructions(for: .lesson) }
        #expect(Set(texts).count == AILevel.allCases.count)
        #expect(texts.allSatisfy { $0.contains("mini exercice") })
        #expect(!PromptBuilder(level: .beginner).instructions(for: .explain).contains("exercice très facile"))
    }
}
