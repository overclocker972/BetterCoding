import Foundation
import Observation
import Core
import Execution
import SettingsStore

/// Mode Leçons : leçon ouverte, vérification de l'exercice, indices, solution, quiz et progression.
///
/// La progression est enregistrée dans Application Support (`lessons-progress.json`) ;
/// chaque exercice est un vrai fichier Python (`Lessons/<id>.py`) ouvert dans l'éditeur,
/// pour que l'élève code au même endroit que d'habitude.
@MainActor
@Observable
final class LessonsModel {
    private(set) var progress: LessonProgress
    /// Leçon ouverte (nil : mode Leçons fermé).
    private(set) var currentLessonID: String?
    /// Dernière vérification de la leçon ouverte.
    private(set) var lastResult: LessonCheckResult?
    private(set) var isChecking = false
    /// Réponse choisie pour chaque question du quiz.
    var quizAnswers: [String: Int] = [:]
    private(set) var quizSubmitted = false
    private(set) var showsSolution = false
    var errorMessage: String?

    let courses: [LessonCourse]
    let progressURL: URL
    let exercisesDirectory: URL
    /// Python utilisé pour vérifier (remplaçable dans les tests).
    var interpreter: () -> URL? = { PythonLocator.defaultInterpreter() }
    private var checkTask: Task<Void, Never>?

    init(directory: URL? = nil, courses: [LessonCourse] = LessonCourse.builtIn) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding", directoryHint: .isDirectory)
        progressURL = base.appending(path: "lessons-progress.json")
        exercisesDirectory = base.appending(path: "Lessons", directoryHint: .isDirectory)
        self.courses = courses
        progress = LessonProgress.load(from: progressURL)
    }

    var isActive: Bool { currentLessonID != nil }

    var currentLesson: Lesson? {
        guard let id = currentLessonID else { return nil }
        for course in courses {
            if let lesson = course.lessons.first(where: { $0.id == id }) { return lesson }
        }
        return progress.generated.first { $0.id == id }
    }

    var currentRecord: LessonRecord? {
        currentLessonID.map { progress.record(for: $0) }
    }

    /// Fichier de l'exercice d'une leçon.
    func exerciseURL(for lesson: Lesson) -> URL {
        exercisesDirectory.appending(path: lesson.fileName)
    }

    /// Crée le fichier de l'exercice avec le code de départ, sans écraser le travail déjà fait.
    @discardableResult
    func prepareExercise(for lesson: Lesson, french: Bool) throws -> URL {
        let url = exerciseURL(for: lesson)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: exercisesDirectory, withIntermediateDirectories: true)
            try Data(lesson.starterCode.resolved(french: french).utf8).write(to: url, options: .atomic)
        }
        return url
    }

    /// Ouvre une leçon : fichier d'exercice dans l'éditeur, disposition « Leçon ».
    func start(_ lesson: Lesson, workspace: WorkspaceSession, layout: LayoutStore, french: Bool) {
        do {
            let url = try prepareExercise(for: lesson, french: french)
            guard workspace.open(url) else { return }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        checkTask?.cancel()
        isChecking = false
        currentLessonID = lesson.id
        lastResult = nil
        quizAnswers = [:]
        quizSubmitted = false
        showsSolution = progress.record(for: lesson.id).solutionShown
        layout.apply(.lesson)
    }

    func close() {
        checkTask?.cancel()
        isChecking = false
        currentLessonID = nil
        lastResult = nil
    }

    /// Texte de l'exercice : l'onglet ouvert s'il existe (même pas encore enregistré), sinon le fichier.
    func exerciseSource(in workspace: WorkspaceSession) -> String? {
        guard let lesson = currentLesson else { return nil }
        let url = exerciseURL(for: lesson).standardizedFileURL
        if let document = workspace.documents.first(where: { $0.url == url }) { return document.text }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Lance les vérifications de la leçon ouverte sur le code de l'élève.
    func check(source: String, safeMode: Bool) {
        guard let lesson = currentLesson, !isChecking else { return }
        guard let python = interpreter() else {
            lastResult = LessonCheckResult(outcomes: lesson.checks.map { _ in .notRun },
                                           failure: L("lessons.noPython"))
            return
        }
        isChecking = true
        let checks = lesson.checks.map(\.expression)
        checkTask = Task { [weak self] in
            let result = await LessonChecker(interpreter: python).check(source: source, checks: checks, safeMode: safeMode)
            guard let self, !Task.isCancelled, self.currentLessonID == lesson.id else { return }
            self.finishCheck(result, of: lesson.id)
        }
    }

    /// Enregistre un résultat de vérification (essai compté sauf si Python n'a pas pu démarrer).
    func finishCheck(_ result: LessonCheckResult, of lessonID: String) {
        lastResult = result
        isChecking = false
        if result.failure == nil {
            progress.recordAttempt(of: lessonID, passed: result.allPassed)
            save()
        }
    }

    func revealHint() {
        guard let lesson = currentLesson else { return }
        progress.revealHint(of: lesson)
        save()
    }

    var canShowSolution: Bool {
        currentLesson.map { progress.canShowSolution(of: $0) } ?? false
    }

    func revealSolution() {
        guard let lesson = currentLesson, progress.canShowSolution(of: lesson) else { return }
        progress.markSolutionShown(of: lesson.id)
        showsSolution = true
        save()
    }

    /// Corrige le quiz ; renvoie le nombre de bonnes réponses.
    @discardableResult
    func submitQuiz() -> Int {
        guard let lesson = currentLesson else { return 0 }
        let score = lesson.quiz.count { quizAnswers[$0.id] == $0.answer }
        quizSubmitted = true
        progress.recordQuiz(of: lesson.id, score: score)
        save()
        return score
    }

    func retryQuiz() {
        quizAnswers = [:]
        quizSubmitted = false
    }

    /// Remet le code de départ dans l'exercice (l'ancien code est remplacé).
    func resetExercise(in workspace: WorkspaceSession, french: Bool) {
        guard let lesson = currentLesson else { return }
        let url = exerciseURL(for: lesson).standardizedFileURL
        let starter = lesson.starterCode.resolved(french: french)
        if let document = workspace.documents.first(where: { $0.url == url }) {
            workspace.updateText(starter, for: document.id)
        } else {
            try? Data(starter.utf8).write(to: url, options: .atomic)
        }
        lastResult = nil
    }

    /// Résumé lisible des vérifications, donné à l'IA pour relire l'exercice.
    func resultSummary(french: Bool) -> String {
        guard let lesson = currentLesson else { return "" }
        guard let result = lastResult else {
            return french ? "Pas encore vérifié." : "Not checked yet."
        }
        var lines: [String] = []
        if let failure = result.failure { lines.append(failure) }
        if result.timedOut { lines.append(french ? "Le programme a dépassé le délai." : "The program timed out.") }
        if let error = result.error {
            let line = error.line.map { french ? " (ligne \($0))" : " (line \($0))" } ?? ""
            lines.append(error.message + line)
        }
        for (check, outcome) in zip(lesson.checks, result.outcomes) {
            switch outcome {
            case .passed: lines.append("✓ " + check.expression)
            case .failed: lines.append("✗ " + check.expression + " — " + check.message.resolved(french: french))
            case .error(let message): lines.append("✗ " + check.expression + " — " + message)
            case .notRun: lines.append("· " + check.expression)
            }
        }
        if !result.output.isEmpty { lines.append((french ? "Sortie :\n" : "Output:\n") + result.output) }
        return lines.joined(separator: "\n")
    }

    private func save() {
        do {
            try progress.save(to: progressURL)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
