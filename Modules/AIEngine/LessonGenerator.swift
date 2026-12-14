public import Foundation
public import Core

/// Exercices de Python créés par l'IA pour un niveau donné : demande au modèle,
/// lecture du JSON reçu et contrôle de son contenu avant de l'ajouter aux leçons.
public enum LessonGenerator {
    /// Ce qui ne va pas dans une réponse du modèle.
    public enum Problem: Error, Equatable, Sendable {
        /// Pas d'objet JSON dans la réponse.
        case noJSON
        /// JSON présent mais illisible.
        case invalidJSON
        /// Champ obligatoire vide ou absent.
        case missing(String)
        /// Vérification refusée (vide, ou trop dangereuse).
        case invalidCheck(String)

        /// Explication en anglais, renvoyée au modèle pour qu'il corrige.
        public var feedback: String {
            switch self {
            case .noJSON: "The answer did not contain a JSON object."
            case .invalidJSON: "The JSON could not be parsed. Return valid JSON only, with escaped newlines in strings."
            case .missing(let field): "The field \"\(field)\" is missing or empty."
            case .invalidCheck(let expression): "This check is not allowed: \(expression). Checks are plain Python expressions, no imports, no dunder names."
            }
        }
    }

    static let maximumChecks = 6
    static let maximumHints = 3
    static let maximumQuestions = 3

    /// Demande d'un exercice. `topic` vide = l'IA choisit une notion adaptée au niveau ;
    /// `known` = titres déjà proposés (pour ne pas les répéter) ; `problem` = défaut de l'essai précédent.
    public static func request(topic: String, level: AILevel, french: Bool, known: [String] = [], problem: Problem? = nil) -> AIRequest {
        let language = french ? "French" : "English"
        let levelText = switch level {
        case .beginner: "a complete beginner (variables, print, if, loops, simple functions)"
        case .intermediate: "an intermediate learner (functions, lists, dictionaries, string methods, comprehensions)"
        case .advanced: "an advanced learner (classes, generators, recursion, algorithms, standard library)"
        }
        let instructions = """
        You write short Python programming exercises for \(levelText). \
        All text for the learner is in \(language). Answer with one JSON object only, no markdown fences, no comments.
        JSON fields:
        - "title": short title.
        - "summary": one sentence.
        - "explanation": the notion explained simply, in Markdown, with a small example (not the solution).
        - "task": what the learner must write, precise enough to be checked (exact variable or function names).
        - "starter_code": Python code to start from, with comments; it must NOT already solve the task.
        - "checks": 1 to \(maximumChecks) objects {"expression": ..., "message": ...}. Each expression is a Python expression \
        evaluated after the learner's code; it sees the learner's variables and functions, plus `output` (all printed text). \
        It is true when the task is done. No imports, no names starting with "__". The message says what is expected.
        - "hints": exactly 3 hints, from vague to precise; none gives the full code.
        - "solution": a complete Python solution that passes every check.
        - "quiz": 1 to \(maximumQuestions) objects {"question": ..., "choices": [2 to 4 strings], "answer": index of the right choice (from 0), "explanation": ...}.
        """
        var prompt = topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Write a new exercise on a notion that suits this level."
            : "Write a new exercise about: \(topic.trimmingCharacters(in: .whitespacesAndNewlines))."
        if !known.isEmpty {
            prompt += "\nDo not repeat these exercises: " + known.prefix(15).joined(separator: "; ") + "."
        }
        if let problem {
            prompt += "\nYour previous answer was rejected. \(problem.feedback) Write the whole JSON object again."
        }
        return AIRequest(instructions: instructions, prompt: prompt, temperature: 0.7, maximumResponseTokens: 2500)
    }

    /// Lit la réponse du modèle et en fait une leçon, ou dit ce qui ne va pas.
    public static func parse(_ response: String, level: AILevel, id: String = "ai-" + UUID().uuidString.prefix(8).lowercased()) throws(Problem) -> Lesson {
        guard let json = extractJSON(response) else { throw .noJSON }
        let draft: Draft
        do {
            draft = try JSONDecoder().decode(Draft.self, from: Data(json.utf8))
        } catch {
            throw .invalidJSON
        }

        let title = try required(draft.title, "title")
        let task = try required(draft.task, "task")
        let solution = try required(draft.solution, "solution")
        let explanation = clean(draft.explanation) ?? ""

        var checks: [LessonCheck] = []
        for check in draft.checks ?? [] {
            let expression = check.expression.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !expression.isEmpty else { continue }
            guard isAllowed(expression) else { throw .invalidCheck(expression) }
            checks.append(LessonCheck(expression, LocalizedText(clean(check.message) ?? expression)))
        }
        guard !checks.isEmpty else { throw .missing("checks") }

        let hints = (draft.hints ?? []).compactMap(clean).prefix(maximumHints).map(LocalizedText.init)
        guard !hints.isEmpty else { throw .missing("hints") }

        // Questions mal formées : ignorées (le quiz est un plus, pas l'essentiel).
        let quiz = (draft.quiz ?? []).enumerated().compactMap { index, question -> QuizQuestion? in
            guard let text = clean(question.question) else { return nil }
            let choices = question.choices.compactMap(clean)
            guard (2...5).contains(choices.count), choices.count == question.choices.count,
                  choices.indices.contains(question.answer) else { return nil }
            return QuizQuestion(id: "\(id)-q\(index + 1)", question: LocalizedText(text),
                                choices: choices.map(LocalizedText.init), answer: question.answer,
                                explanation: LocalizedText(clean(question.explanation) ?? ""))
        }

        let starter = clean(draft.starterCode).map { $0 + "\n" } ?? "# " + task.replacingOccurrences(of: "\n", with: "\n# ") + "\n"
        return Lesson(
            id: id, title: LocalizedText(title), summary: LocalizedText(clean(draft.summary) ?? title),
            explanation: LocalizedText(explanation), task: LocalizedText(task), starterCode: LocalizedText(starter),
            checks: Array(checks.prefix(maximumChecks)), hints: Array(hints), solution: solution + "\n",
            quiz: Array(quiz.prefix(maximumQuestions)),
            difficulty: LessonDifficulty(rawValue: level.rawValue) ?? .beginner
        )
    }

    // MARK: - Détails

    private struct Draft: Decodable {
        struct Check: Decodable {
            var expression: String
            var message: String?
        }
        struct Question: Decodable {
            var question: String?
            var choices: [String]
            var answer: Int
            var explanation: String?
        }
        var title: String?
        var summary: String?
        var explanation: String?
        var task: String?
        var starterCode: String?
        var checks: [Check]?
        var hints: [String]?
        var solution: String?
        var quiz: [Question]?

        enum CodingKeys: String, CodingKey {
            case title, summary, explanation, task, checks, hints, solution, quiz
            case starterCode = "starter_code"
        }
    }

    /// L'objet JSON de la réponse : sans clôtures Markdown ni texte autour.
    static func extractJSON(_ response: String) -> String? {
        guard let start = response.firstIndex(of: "{"), let end = response.lastIndex(of: "}"), start < end else { return nil }
        return String(response[start...end])
    }

    private static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func required(_ text: String?, _ field: String) throws(Problem) -> String {
        guard let value = clean(text) else { throw .missing(field) }
        return value
    }

    /// Une vérification ne fait que regarder le résultat : pas d'import ni de nom spécial.
    static func isAllowed(_ expression: String) -> Bool {
        let banned = ["__", "import", "open(", "exec(", "eval(", "compile(", "globals(", "getattr(", "setattr(", "delattr("]
        return !expression.contains("\n") && !banned.contains { expression.contains($0) }
    }
}
