import Foundation
import Testing
import Core
import Execution
import AIEngine
import SettingsStore
@testable import Workbench

/// Modèle du mode Leçons : fichiers d'exercice, essais, quiz et progression enregistrée.
@MainActor
@Suite("Mode Leçons — modèle")
struct LessonsModelTests {
    let directory: URL
    let defaults: UserDefaults
    let suiteName = "LessonsModelTests-\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "LessonsModelTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    private func makeWorkspace() -> WorkspaceSession {
        WorkspaceSession(scratchDirectory: directory.appending(path: "Scratch"), defaults: defaults)
    }

    private var firstLesson: Lesson { LessonCourse.python.lessons[0] }

    @Test func prepareExerciseNeverOverwritesWork() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = LessonsModel(directory: directory)
        let url = try model.prepareExercise(for: firstLesson, french: true)
        #expect(try String(contentsOf: url, encoding: .utf8) == firstLesson.starterCode.resolved(french: true))

        try Data("print('mon travail')\n".utf8).write(to: url)
        _ = try model.prepareExercise(for: firstLesson, french: true)
        #expect(try String(contentsOf: url, encoding: .utf8) == "print('mon travail')\n")
    }

    @Test func startOpensExerciseAndAppliesLessonLayout() throws {
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName) }
        let model = LessonsModel(directory: directory)
        let workspace = makeWorkspace()
        let layout = LayoutStore(defaults: defaults)
        model.start(firstLesson, workspace: workspace, layout: layout, french: true)

        #expect(model.isActive)
        #expect(model.currentLesson?.id == firstLesson.id)
        #expect(workspace.selected?.url == model.exerciseURL(for: firstLesson).standardizedFileURL)
        #expect(layout.layout.showCode && layout.layout.showPreview && !layout.layout.showSidebar)
        #expect(model.exerciseSource(in: workspace) == firstLesson.starterCode.resolved(french: true))

        model.close()
        #expect(!model.isActive)
    }

    @Test func finishCheckCountsAttemptsAndSaves() throws {
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName) }
        let model = LessonsModel(directory: directory)
        model.start(firstLesson, workspace: makeWorkspace(), layout: LayoutStore(defaults: defaults), french: true)
        let checks = firstLesson.checks.count

        model.finishCheck(LessonCheckResult(outcomes: Array(repeating: .failed, count: checks)), of: firstLesson.id)
        #expect(model.currentRecord?.attempts == 1)
        #expect(model.currentRecord?.completed == false)

        // Python qui ne démarre pas : l'essai ne compte pas.
        model.finishCheck(LessonCheckResult(outcomes: [], failure: "boum"), of: firstLesson.id)
        #expect(model.currentRecord?.attempts == 1)

        model.finishCheck(LessonCheckResult(outcomes: Array(repeating: .passed, count: checks)), of: firstLesson.id)
        #expect(model.currentRecord?.completed == true)

        // La progression est relue depuis le disque.
        let reloaded = LessonsModel(directory: directory)
        #expect(reloaded.progress.record(for: firstLesson.id).completed)
        #expect(reloaded.progress.record(for: firstLesson.id).attempts == 2)
    }

    @Test func quizScoreAndRetry() throws {
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName) }
        let lesson = try #require(LessonCourse.python.lessons.first { $0.quiz.count >= 2 })
        let model = LessonsModel(directory: directory)
        model.start(lesson, workspace: makeWorkspace(), layout: LayoutStore(defaults: defaults), french: true)

        let first = lesson.quiz[0], second = lesson.quiz[1]
        model.quizAnswers[first.id] = first.answer
        model.quizAnswers[second.id] = (second.answer + 1) % second.choices.count
        #expect(model.submitQuiz() == 1)
        #expect(model.quizSubmitted)
        #expect(model.currentRecord?.bestQuizScore == 1)

        model.retryQuiz()
        #expect(model.quizAnswers.isEmpty)
        #expect(!model.quizSubmitted)
    }

    @Test func solutionUnlocksAfterHints() throws {
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName) }
        let model = LessonsModel(directory: directory)
        model.start(firstLesson, workspace: makeWorkspace(), layout: LayoutStore(defaults: defaults), french: true)
        #expect(!model.canShowSolution)
        model.revealSolution()
        #expect(!model.showsSolution)

        for _ in firstLesson.hints { model.revealHint() }
        #expect(model.canShowSolution)
        model.revealSolution()
        #expect(model.showsSolution)
    }

    @Test func resetExerciseRestoresStarterInOpenTab() throws {
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName) }
        let model = LessonsModel(directory: directory)
        let workspace = makeWorkspace()
        model.start(firstLesson, workspace: workspace, layout: LayoutStore(defaults: defaults), french: true)
        let document = try #require(workspace.selected)
        workspace.updateText("x = 1\n", for: document.id)
        #expect(model.exerciseSource(in: workspace) == "x = 1\n")

        model.resetExercise(in: workspace, french: true)
        #expect(model.exerciseSource(in: workspace) == firstLesson.starterCode.resolved(french: true))
    }

    @Test func gitPanelFlagFollowsSidebarMode() {
        let git = GitModel(workspace: makeWorkspace())
        #expect(git.sidebarMode == .explorer)
        git.showsPanel = true
        #expect(git.sidebarMode == .git)
        git.sidebarMode = .lessons
        #expect(!git.showsPanel)
        git.showsPanel = false
        #expect(git.sidebarMode == .explorer)
    }
}

/// Réponses préparées à l'avance, données une par une comme si l'IA répondait.
private actor ScriptedReplies {
    private var replies: [String]
    private(set) var prompts: [String] = []
    init(_ replies: [String]) { self.replies = replies }
    func next(_ request: AIRequest) -> String {
        prompts.append(request.prompt)
        return replies.isEmpty ? "" : replies.removeFirst()
    }
}

@MainActor
@Suite("Mode Leçons — exercices de l'IA")
struct LessonsGenerationTests {
    static let lessonJSON = """
    {"title": "Somme", "task": "Crée total = 10.", "starter_code": "total = 0",
     "checks": [{"expression": "total == 10", "message": "total doit valoir 10"}],
     "hints": ["Une affectation."], "solution": "total = 10"}
    """

    private func makeModel() -> (LessonsModel, URL) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "LessonsGen-\(UUID().uuidString)", directoryHint: .isDirectory)
        let model = LessonsModel(directory: directory)
        model.interpreter = { nil }
        return (model, directory)
    }

    @Test func retriesAfterInvalidReplyThenSaves() async throws {
        let (model, directory) = makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let replies = ScriptedReplies(["Je ne sais pas.", Self.lessonJSON])
        let lesson = await model.generate(topic: "", level: .beginner, french: true, safeMode: true) { try await replies.next($0) }
        let made = try #require(lesson)
        #expect(made.title.resolved(french: true) == "Somme")
        #expect(model.progress.generated.map(\.id) == [made.id])
        #expect(!model.isGenerating)
        #expect(model.errorMessage == nil)
        let prompts = await replies.prompts
        #expect(prompts.count == 2)
        #expect(prompts[1].contains("rejected"))
        // Enregistré : un nouveau modèle le retrouve.
        #expect(LessonsModel(directory: directory).progress.generated.map(\.id) == [made.id])

        model.removeGenerated(made)
        #expect(model.progress.generated.isEmpty)
    }

    @Test func givesUpAfterTwoBadReplies() async {
        let (model, directory) = makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let replies = ScriptedReplies(["non", "toujours pas"])
        let lesson = await model.generate(topic: "x", level: .beginner, french: true, safeMode: true) { try await replies.next($0) }
        #expect(lesson == nil)
        #expect(model.progress.generated.isEmpty)
        #expect(model.errorMessage != nil)
    }

    @Test(.enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
    func rejectsLessonWhoseSolutionFails() async throws {
        let (model, directory) = makeModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        model.interpreter = { PythonLocator.defaultInterpreter() }
        let broken = Self.lessonJSON.replacingOccurrences(of: "\"solution\": \"total = 10\"", with: "\"solution\": \"total = 9\"")
        let replies = ScriptedReplies([broken, Self.lessonJSON])
        let lesson = await model.generate(topic: "", level: .beginner, french: true, safeMode: true) { try await replies.next($0) }
        #expect(lesson != nil)
        let prompts = await replies.prompts
        #expect(prompts.count == 2)
        #expect(prompts[1].contains("does not pass your own checks"))
    }
}
