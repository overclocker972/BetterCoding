import Foundation
import PDFKit
import Testing
import Core
import Execution
import SettingsStore
@testable import Workbench

/// Bilan d'une leçon réussie : rempli depuis le modèle, écrit en HTML et en PDF.
@MainActor
@Suite("Bilan de leçon — export")
struct LessonReportExportTests {
    let directory: URL
    let defaults: UserDefaults
    let suiteName = "LessonReportExportTests-\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "LessonReportExportTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    private func passedLesson() -> (LessonsModel, WorkspaceSession, Lesson) {
        let lesson = LessonCourse.python.lessons[0]
        let model = LessonsModel(directory: directory)
        let workspace = WorkspaceSession(scratchDirectory: directory.appending(path: "Scratch"), defaults: defaults)
        model.start(lesson, workspace: workspace, layout: LayoutStore(defaults: defaults), french: true)
        model.finishCheck(LessonCheckResult(outcomes: Array(repeating: .passed, count: lesson.checks.count)), of: lesson.id)
        return (model, workspace, lesson)
    }

    @Test func reportUsesCourseRecordAndCurrentCode() throws {
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName) }
        let (model, workspace, lesson) = passedLesson()
        let report = try #require(model.currentReport(in: workspace, french: true))
        #expect(report.courseTitle == LessonCourse.python.title.resolved(french: true))
        #expect(report.lessonTitle == lesson.title.resolved(french: true))
        #expect(report.code == lesson.starterCode.resolved(french: true))
        #expect(report.facts.contains { $0.label == "Vérifications lancées" && $0.value == "1" })
    }

    @Test func writesHTMLAndPDF() throws {
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName) }
        let (model, workspace, lesson) = passedLesson()
        let report = try #require(model.currentReport(in: workspace, french: true))

        let htmlURL = directory.appending(path: "bilan.html")
        try LessonReportExport.write(report, format: .html, to: htmlURL)
        let html = try String(contentsOf: htmlURL, encoding: .utf8)
        #expect(html.contains(CodeExport.escapeHTML(lesson.title.resolved(french: true))))

        let pdfURL = directory.appending(path: "bilan.pdf")
        try LessonReportExport.write(report, format: .pdf, to: pdfURL)
        let pdf = try #require(PDFDocument(url: pdfURL))
        #expect(pdf.pageCount >= 1)
        let text = pdf.string ?? ""
        #expect(text.contains(lesson.title.resolved(french: true)))
        #expect(text.contains("Mon code"))
    }
}
