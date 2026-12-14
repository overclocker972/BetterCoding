import Foundation
import Testing
import Core

@Suite("Leçons : parcours et progression")
struct LessonsTests {
    private var course: LessonCourse { .python }

    @Test func builtInCourseIsComplete() {
        #expect(course.lessons.count == 8)
        let ids = course.lessons.map(\.id)
        #expect(Set(ids).count == ids.count, "identifiants uniques")
        let quizIDs = course.lessons.flatMap { $0.quiz.map(\.id) }
        #expect(Set(quizIDs).count == quizIDs.count)
        for lesson in course.lessons {
            #expect(lesson.hints.count == 3, "\(lesson.id) : 3 indices")
            #expect(!lesson.checks.isEmpty, "\(lesson.id) : au moins une vérification")
            #expect(!lesson.quiz.isEmpty, "\(lesson.id) : un quiz")
            #expect(!lesson.solution.isEmpty)
            for text in [lesson.title, lesson.summary, lesson.explanation, lesson.task, lesson.starterCode] {
                #expect(!text.fr.isEmpty && !text.en.isEmpty, "\(lesson.id) : texte FR et EN")
            }
            for question in lesson.quiz {
                #expect(question.choices.count >= 2)
                #expect(question.choices.indices.contains(question.answer), "\(question.id) : réponse valide")
            }
        }
    }

    @Test func lessonLookupAndFileName() {
        #expect(LessonCourse.lesson(id: "py-03-functions")?.title.en == "Functions")
        #expect(LessonCourse.lesson(id: "inconnue") == nil)
        let generated = Lesson(
            id: "ai/Exo 1", title: LocalizedText("Exo"), summary: LocalizedText(""), explanation: LocalizedText(""),
            task: LocalizedText(""), starterCode: LocalizedText(""), checks: [], hints: [], solution: "x = 1"
        )
        #expect(LessonCourse.lesson(id: "ai/Exo 1", generated: [generated]) == generated)
        #expect(generated.fileName == "ai-exo-1.py")
        #expect(course.lessons[0].fileName == "py-01-variables.py")
    }

    @Test func localizedTextFallsBack() {
        #expect(LocalizedText(fr: "bonjour", en: "hello").resolved(french: true) == "bonjour")
        #expect(LocalizedText(fr: "bonjour", en: "hello").resolved(french: false) == "hello")
        #expect(LocalizedText(fr: "", en: "hello").resolved(french: true) == "hello")
    }

    @Test func attemptsAndCompletion() {
        var progress = LessonProgress()
        let lesson = course.lessons[0]
        #expect(progress.nextLesson(in: course)?.id == lesson.id)
        progress.recordAttempt(of: lesson.id, passed: false)
        #expect(progress.record(for: lesson.id).attempts == 1)
        #expect(!progress.record(for: lesson.id).completed)
        let date = Date(timeIntervalSince1970: 1_000_000)
        progress.recordAttempt(of: lesson.id, passed: true, at: date)
        progress.recordAttempt(of: lesson.id, passed: true, at: Date())
        let record = progress.record(for: lesson.id)
        #expect(record.completed && record.attempts == 3)
        #expect(record.completedAt == date, "la première réussite est gardée")
        #expect(progress.completedCount(in: course) == 1)
        #expect(progress.fraction(of: course) == 1.0 / 8.0)
        #expect(progress.nextLesson(in: course)?.id == course.lessons[1].id)
    }

    @Test func solutionUnlocksAfterHintsOrAttempts() {
        let lesson = course.lessons[2]
        var progress = LessonProgress()
        #expect(!progress.canShowSolution(of: lesson))
        #expect(progress.revealHint(of: lesson) == 1)
        progress.revealHint(of: lesson)
        #expect(!progress.canShowSolution(of: lesson))
        progress.revealHint(of: lesson)
        #expect(progress.revealHint(of: lesson) == 3, "pas plus d'indices qu'il n'y en a")
        #expect(progress.canShowSolution(of: lesson))

        var other = LessonProgress()
        for _ in 0..<LessonProgress.attemptsBeforeSolution { other.recordAttempt(of: lesson.id, passed: false) }
        #expect(other.canShowSolution(of: lesson))
        other.markSolutionShown(of: lesson.id)
        #expect(other.record(for: lesson.id).solutionShown)
    }

    @Test func quizKeepsBestScore() {
        var progress = LessonProgress()
        progress.recordQuiz(of: "py-01-variables", score: 2)
        progress.recordQuiz(of: "py-01-variables", score: 1)
        #expect(progress.record(for: "py-01-variables").bestQuizScore == 2)
    }

    @Test func generatedLessonsAreCapped() {
        var progress = LessonProgress()
        func make(_ i: Int) -> Lesson {
            Lesson(id: "ai-\(i)", title: LocalizedText("\(i)"), summary: LocalizedText(""), explanation: LocalizedText(""),
                   task: LocalizedText(""), starterCode: LocalizedText(""), checks: [], hints: [], solution: "")
        }
        for i in 0..<5 {
            progress.addGenerated(make(i), limit: 3)
            progress.recordAttempt(of: "ai-\(i)", passed: true)
        }
        #expect(progress.generated.map(\.id) == ["ai-4", "ai-3", "ai-2"])
        #expect(progress.records["ai-0"] == nil, "le suivi des exercices retirés est oublié")
        progress.addGenerated(make(2), limit: 3)
        #expect(progress.generated.map(\.id) == ["ai-2", "ai-4", "ai-3"], "pas de doublon")
        progress.removeGenerated("ai-4")
        #expect(progress.generated.map(\.id) == ["ai-2", "ai-3"])
        #expect(progress.records["ai-4"] == nil)
    }

    @Test func saveAndLoadRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "bc-lessons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "progress.json")
        #expect(LessonProgress.load(from: url) == LessonProgress(), "fichier absent = vide")

        var progress = LessonProgress()
        progress.recordAttempt(of: "py-01-variables", passed: true, at: Date(timeIntervalSince1970: 1_700_000_000))
        progress.revealHint(of: course.lessons[1])
        progress.recordQuiz(of: "py-01-variables", score: 2)
        progress.addGenerated(course.lessons[4])
        try progress.save(to: url)
        #expect(LessonProgress.load(from: url) == progress)

        try Data("pas du json".utf8).write(to: url)
        #expect(LessonProgress.load(from: url) == LessonProgress(), "fichier abîmé = vide, sans planter")
    }

    @Test func oldFilesWithMissingFieldsStillLoad() throws {
        let json = #"{"records": {"py-01-variables": {"completed": true}}}"#
        let decoded = try JSONDecoder().decode(LessonProgress.self, from: Data(json.utf8))
        #expect(decoded.record(for: "py-01-variables").completed)
        #expect(decoded.record(for: "py-01-variables").attempts == 0)
        #expect(decoded.generated.isEmpty)
    }
}
