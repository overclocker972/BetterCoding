import Foundation
import Testing
import Core
import Execution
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
