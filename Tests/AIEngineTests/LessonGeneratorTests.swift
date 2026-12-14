import Testing
import Core
@testable import AIEngine

/// Exercices inventés par l'IA : demande envoyée et contrôle du JSON reçu.
@Suite("Générateur d'exercices")
struct LessonGeneratorTests {
    static let valid = """
    {"title": "Doubler", "summary": "Une fonction qui double.", "explanation": "Une **fonction** renvoie une valeur.",
     "task": "Écris double(n) qui renvoie 2 * n.", "starter_code": "def double(n):\\n    pass",
     "checks": [{"expression": "double(3) == 6", "message": "double(3) doit valoir 6"}],
     "hints": ["Utilise return.", "Multiplie n.", "return n * 2"],
     "solution": "def double(n):\\n    return n * 2",
     "quiz": [{"question": "Que fait return ?", "choices": ["Renvoie une valeur", "Affiche"], "answer": 0, "explanation": "Il renvoie."}]}
    """

    @Test func parsesValidLesson() throws {
        let lesson = try LessonGenerator.parse(Self.valid, level: .intermediate, id: "ai-test")
        #expect(lesson.id == "ai-test")
        #expect(lesson.title.resolved(french: true) == "Doubler")
        #expect(lesson.starterCode.resolved(french: false) == "def double(n):\n    pass\n")
        #expect(lesson.checks.map(\.expression) == ["double(3) == 6"])
        #expect(lesson.hints.count == 3)
        #expect(lesson.solution == "def double(n):\n    return n * 2\n")
        #expect(lesson.quiz.count == 1)
        #expect(lesson.quiz[0].id == "ai-test-q1")
        #expect(lesson.difficulty == .intermediate)
    }

    @Test func acceptsMarkdownFencesAndText() throws {
        let reply = "Voici l'exercice :\n```json\n\(Self.valid)\n```\nBon courage !"
        let lesson = try LessonGenerator.parse(reply, level: .beginner)
        #expect(lesson.id.hasPrefix("ai-"))
        #expect(lesson.difficulty == .beginner)
    }

    @Test func reportsMissingOrBrokenContent() {
        #expect(throws: LessonGenerator.Problem.noJSON) { try LessonGenerator.parse("Désolé.", level: .beginner) }
        #expect(throws: LessonGenerator.Problem.invalidJSON) { try LessonGenerator.parse("{title: oups}", level: .beginner) }
        let noSolution = Self.valid.replacingOccurrences(of: "\"solution\"", with: "\"autre\"")
        #expect(throws: LessonGenerator.Problem.missing("solution")) { try LessonGenerator.parse(noSolution, level: .beginner) }
        let noHints = Self.valid.replacingOccurrences(of: "\"hints\"", with: "\"rien\"")
        #expect(throws: LessonGenerator.Problem.missing("hints")) { try LessonGenerator.parse(noHints, level: .beginner) }
    }

    @Test func refusesDangerousChecks() {
        for expression in ["__import__('os')", "open('x').read() == ''", "eval('1')", "import os"] {
            let reply = Self.valid.replacingOccurrences(of: "double(3) == 6\"", with: "\(expression)\"")
            #expect(throws: LessonGenerator.Problem.invalidCheck(expression)) { try LessonGenerator.parse(reply, level: .beginner) }
        }
        #expect(LessonGenerator.isAllowed("len(output) > 0 and total == 10"))
    }

    @Test func dropsMalformedQuizQuestions() throws {
        let reply = Self.valid.replacingOccurrences(of: "\"answer\": 0", with: "\"answer\": 7")
        let lesson = try LessonGenerator.parse(reply, level: .beginner)
        #expect(lesson.quiz.isEmpty)
    }

    @Test func starterDefaultsToTaskAsComment() throws {
        let reply = Self.valid.replacingOccurrences(of: "\"starter_code\"", with: "\"ignored\"")
        let lesson = try LessonGenerator.parse(reply, level: .beginner)
        #expect(lesson.starterCode.resolved(french: true) == "# Écris double(n) qui renvoie 2 * n.\n")
    }

    @Test func requestCarriesTopicLevelKnownAndFeedback() {
        let request = LessonGenerator.request(topic: "  les boucles ", level: .advanced, french: true,
                                              known: ["Doubler"], problem: .missing("checks"))
        #expect(request.instructions.contains("French"))
        #expect(request.instructions.contains("advanced"))
        #expect(request.prompt.contains("about: les boucles."))
        #expect(request.prompt.contains("Doubler"))
        #expect(request.prompt.contains("\"checks\""))
        let free = LessonGenerator.request(topic: "", level: .beginner, french: false)
        #expect(free.instructions.contains("English"))
        #expect(free.prompt.contains("suits this level"))
        #expect(!free.prompt.contains("rejected"))
    }
}
