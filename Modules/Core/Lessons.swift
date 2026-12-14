public import Foundation

/// Texte en français et en anglais (contenu des leçons).
public struct LocalizedText: Codable, Hashable, Sendable {
    public var fr: String
    public var en: String

    public init(fr: String, en: String) {
        self.fr = fr
        self.en = en
    }

    /// Même texte dans les deux langues (exercices générés par l'IA).
    public init(_ text: String) {
        self.init(fr: text, en: text)
    }

    public func resolved(french: Bool) -> String {
        let text = french ? fr : en
        return text.isEmpty ? (french ? en : fr) : text
    }
}

/// Difficulté d'une leçon (mêmes valeurs que le niveau choisi à l'accueil).
public enum LessonDifficulty: String, Codable, CaseIterable, Sendable {
    case beginner, intermediate, advanced
}

/// Une vérification de l'exercice : expression Python évaluée après le code de l'élève.
///
/// L'expression voit les variables et fonctions du code, plus `output` (tout le texte
/// affiché par `print`). Vraie = réussie. Le message explique ce qui est attendu.
public struct LessonCheck: Codable, Hashable, Sendable {
    public var expression: String
    public var message: LocalizedText

    public init(_ expression: String, _ message: LocalizedText) {
        self.expression = expression
        self.message = message
    }
}

/// Une question de quiz à choix multiple.
public struct QuizQuestion: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var question: LocalizedText
    public var choices: [LocalizedText]
    /// Index de la bonne réponse dans `choices`.
    public var answer: Int
    /// Montrée après la réponse, juste ou fausse.
    public var explanation: LocalizedText

    public init(id: String, question: LocalizedText, choices: [LocalizedText], answer: Int, explanation: LocalizedText) {
        self.id = id
        self.question = question
        self.choices = choices
        self.answer = answer
        self.explanation = explanation
    }
}

/// Une leçon : une notion expliquée, un exercice vérifié automatiquement, des indices et un quiz.
public struct Lesson: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: LocalizedText
    /// Une ligne, montrée dans la liste du parcours.
    public var summary: LocalizedText
    /// Explication en Markdown.
    public var explanation: LocalizedText
    /// Énoncé de l'exercice (Markdown).
    public var task: LocalizedText
    /// Code de départ ouvert dans l'éditeur.
    public var starterCode: LocalizedText
    public var checks: [LessonCheck]
    /// Indices progressifs : du plus vague au plus précis. Aucun ne donne le code complet.
    public var hints: [LocalizedText]
    /// Une solution possible, montrée seulement quand elle est débloquée.
    public var solution: String
    public var quiz: [QuizQuestion]
    public var difficulty: LessonDifficulty

    public init(
        id: String, title: LocalizedText, summary: LocalizedText, explanation: LocalizedText,
        task: LocalizedText, starterCode: LocalizedText, checks: [LessonCheck], hints: [LocalizedText],
        solution: String, quiz: [QuizQuestion] = [], difficulty: LessonDifficulty = .beginner
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.explanation = explanation
        self.task = task
        self.starterCode = starterCode
        self.checks = checks
        self.hints = hints
        self.solution = solution
        self.quiz = quiz
        self.difficulty = difficulty
    }

    /// Nom du fichier d'exercice (`03-fonctions.py`) : lisible et sans caractères spéciaux.
    public var fileName: String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
        let base = String(id.lowercased().map { allowed.contains($0) ? $0 : "-" })
        return (base.isEmpty ? "exercice" : base) + ".py"
    }
}

/// Un parcours : des leçons dans l'ordre.
public struct LessonCourse: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: LocalizedText
    public var lessons: [Lesson]

    public init(id: String, title: LocalizedText, lessons: [Lesson]) {
        self.id = id
        self.title = title
        self.lessons = lessons
    }
}

// MARK: - Suivi de progression

/// Ce que l'élève a fait sur une leçon.
public struct LessonRecord: Codable, Equatable, Sendable {
    /// Exercice réussi (toutes les vérifications passent).
    public var completed = false
    public var completedAt: Date?
    /// Nombre de vérifications lancées.
    public var attempts = 0
    /// Nombre d'indices déjà montrés.
    public var hintsShown = 0
    public var solutionShown = false
    /// Meilleur nombre de bonnes réponses au quiz.
    public var bestQuizScore: Int?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case completed, completedAt, attempts, hintsShown, solutionShown, bestQuizScore
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        attempts = try c.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        hintsShown = try c.decodeIfPresent(Int.self, forKey: .hintsShown) ?? 0
        solutionShown = try c.decodeIfPresent(Bool.self, forKey: .solutionShown) ?? false
        bestQuizScore = try c.decodeIfPresent(Int.self, forKey: .bestQuizScore)
    }
}

/// Progression dans tous les parcours, plus les exercices générés par l'IA.
public struct LessonProgress: Codable, Equatable, Sendable {
    /// Essais ratés après lesquels la solution peut être montrée.
    public static let attemptsBeforeSolution = 3

    /// Clé : identifiant de la leçon.
    public var records: [String: LessonRecord] = [:]
    /// Exercices créés par l'IA, gardés d'une session à l'autre (le plus récent en premier).
    public var generated: [Lesson] = []

    public init() {}

    public func record(for lessonID: String) -> LessonRecord {
        records[lessonID] ?? LessonRecord()
    }

    /// Note un essai ; une réussite marque la leçon terminée (une seule fois).
    public mutating func recordAttempt(of lessonID: String, passed: Bool, at date: Date = Date()) {
        var record = record(for: lessonID)
        record.attempts += 1
        if passed && !record.completed {
            record.completed = true
            record.completedAt = date
        }
        records[lessonID] = record
    }

    /// Montre l'indice suivant ; renvoie le nombre d'indices visibles.
    @discardableResult
    public mutating func revealHint(of lesson: Lesson) -> Int {
        var record = record(for: lesson.id)
        record.hintsShown = min(record.hintsShown + 1, lesson.hints.count)
        records[lesson.id] = record
        return record.hintsShown
    }

    /// La solution se débloque après tous les indices, ou après plusieurs essais ratés, ou une fois réussi.
    public func canShowSolution(of lesson: Lesson) -> Bool {
        let record = record(for: lesson.id)
        return record.completed || record.hintsShown >= lesson.hints.count
            || record.attempts >= Self.attemptsBeforeSolution
    }

    public mutating func markSolutionShown(of lessonID: String) {
        var record = record(for: lessonID)
        record.solutionShown = true
        records[lessonID] = record
    }

    /// Garde le meilleur score au quiz.
    public mutating func recordQuiz(of lessonID: String, score: Int) {
        var record = record(for: lessonID)
        record.bestQuizScore = max(record.bestQuizScore ?? 0, score)
        records[lessonID] = record
    }

    public func completedCount(in course: LessonCourse) -> Int {
        course.lessons.count { record(for: $0.id).completed }
    }

    /// Part du parcours terminée (0…1).
    public func fraction(of course: LessonCourse) -> Double {
        course.lessons.isEmpty ? 0 : Double(completedCount(in: course)) / Double(course.lessons.count)
    }

    /// Première leçon pas encore réussie (nil = parcours fini).
    public func nextLesson(in course: LessonCourse) -> Lesson? {
        course.lessons.first { !record(for: $0.id).completed }
    }

    /// Ajoute un exercice de l'IA en tête de liste ; garde au plus `limit` exercices.
    public mutating func addGenerated(_ lesson: Lesson, limit: Int = 30) {
        generated.removeAll { $0.id == lesson.id }
        generated.insert(lesson, at: 0)
        if generated.count > limit {
            for removed in generated[limit...] { records[removed.id] = nil }
            generated.removeLast(generated.count - limit)
        }
    }

    public mutating func removeGenerated(_ lessonID: String) {
        generated.removeAll { $0.id == lessonID }
        records[lessonID] = nil
    }

    private enum CodingKeys: String, CodingKey { case records, generated }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        records = try c.decodeIfPresent([String: LessonRecord].self, forKey: .records) ?? [:]
        generated = try c.decodeIfPresent([Lesson].self, forKey: .generated) ?? []
    }

    /// Lit la progression enregistrée ; fichier absent ou illisible = progression vide.
    public static func load(from url: URL) -> LessonProgress {
        guard let data = try? Data(contentsOf: url) else { return LessonProgress() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(LessonProgress.self, from: data)) ?? LessonProgress()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
