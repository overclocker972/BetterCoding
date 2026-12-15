import Foundation
import Testing
@testable import Core

@Suite struct LessonReportTests {
    private func lesson(quiz: Bool = true) -> Lesson {
        Lesson(
            id: "base/03 Fonctions", title: LocalizedText(fr: "Les fonctions", en: "Functions"),
            summary: LocalizedText(""), explanation: LocalizedText(""),
            task: LocalizedText(fr: "Écris une fonction <double>.", en: "Write a <double> function."),
            starterCode: LocalizedText(""), checks: [],
            hints: [LocalizedText("a"), LocalizedText("b"), LocalizedText("c")], solution: "",
            quiz: quiz ? [QuizQuestion(id: "q1", question: LocalizedText("?"), choices: [LocalizedText("x")], answer: 0,
                                       explanation: LocalizedText(""))] : [],
            difficulty: .intermediate)
    }

    private var record: LessonRecord {
        var record = LessonRecord()
        record.completed = true
        record.completedAt = Date(timeIntervalSince1970: 1_797_000_000)
        record.attempts = 4
        record.hintsShown = 2
        record.bestQuizScore = 1
        return record
    }

    @Test func factsInFrench() {
        let course = LessonCourse(id: "base", title: LocalizedText(fr: "Les bases", en: "Basics"), lessons: [])
        let report = LessonReport(course: course, lesson: lesson(), record: record, code: "x = 1",
                                  french: true, timeZone: TimeZone(identifier: "UTC")!)
        #expect(report.title == "Les bases — Les fonctions")
        let values = Dictionary(uniqueKeysWithValues: report.facts.map { ($0.label, $0.value) })
        #expect(values["Vérifications lancées"] == "4")
        #expect(values["Indices utilisés"] == "2 / 3")
        #expect(values["Solution regardée"] == "Non")
        #expect(values["Quiz (meilleur score)"] == "1 / 1")
        #expect(values["Niveau"] == "Intermédiaire")
        #expect(values["Réussie le"]?.contains("2026") == true)
        #expect(report.suggestedFileName(lessonID: "base/03 Fonctions") == "bilan-base-03-fonctions")
    }

    @Test func englishWithoutCourseOrQuiz() {
        let report = LessonReport(course: nil, lesson: lesson(quiz: false), record: record, code: "", french: false)
        #expect(report.title == "Functions")
        #expect(!report.facts.contains { $0.label.hasPrefix("Quiz") })
        #expect(report.facts.first?.label == "Completed on")
    }

    @Test func htmlIsEscapedAndColored() {
        let report = LessonReport(course: nil, lesson: lesson(), record: record,
                                  code: "def double(n):\n    return n * 2", french: true)
        let html = report.html()
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("Écris une fonction &lt;double&gt;."))
        #expect(!html.contains("<double>"))
        #expect(html.contains("<pre class=\"code\""))
        #expect(html.contains(">def</span>"))
        #expect(html.contains("lang=\"fr\""))
    }
}
