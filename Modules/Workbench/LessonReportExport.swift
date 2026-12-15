import AppKit
import Core
import UniformTypeIdentifiers

/// Export du bilan d'une leçon réussie (HTML ou PDF).
@MainActor
enum LessonReportExport {
    enum Format { case html, pdf }

    static func export(_ report: LessonReport, lessonID: String, format: Format) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .html ? .html : .pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = report.suggestedFileName(lessonID: lessonID) + (format == .html ? ".html" : ".pdf")
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        panel.message = L("lessons.report.panel")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try write(report, format: format, to: url)
        } catch {
            CodeExportPanels.fail(error)
        }
    }

    static func write(_ report: LessonReport, format: Format, to url: URL) throws {
        switch format {
        case .html:
            try Data(report.html().utf8).write(to: url, options: .atomic)
        case .pdf:
            try CodeExportPanels.writePDF(attributed(report), background: .white, to: url)
        }
    }

    /// Bilan mis en forme pour le PDF (thème clair).
    static func attributed(_ report: LessonReport) -> NSAttributedString {
        let theme = CodeTheme.light
        let ink = NSColor(hex: theme.foreground)
        let muted = NSColor(hex: 0x6B6B76)
        let result = NSMutableAttributedString()
        func add(_ text: String, _ font: NSFont, _ color: NSColor = ink, spacing: CGFloat = 0) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = spacing
            result.append(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style,
            ]))
        }
        if let course = report.courseTitle {
            add(course.uppercased() + "\n", .systemFont(ofSize: 9, weight: .medium), muted)
        }
        add(report.lessonTitle + "\n", .systemFont(ofSize: 18, weight: .bold), spacing: 2)
        add("✓ " + report.badge + "\n", .systemFont(ofSize: 10, weight: .semibold), NSColor(hex: 0x1F9D55), spacing: 2)
        for (index, fact) in report.facts.enumerated() {
            add(fact.label + (report.french ? " : " : ": "), .systemFont(ofSize: 10), muted, spacing: index == 0 ? 10 : 1)
            add(fact.value + "\n", .systemFont(ofSize: 10, weight: .semibold))
        }
        add(report.taskHeading + "\n", .systemFont(ofSize: 12, weight: .semibold), spacing: 16)
        add(report.task + "\n", .systemFont(ofSize: 10), spacing: 4)
        add(report.codeHeading + "\n", .systemFont(ofSize: 12, weight: .semibold), spacing: 16)
        result.append(CodeExportPanels.attributedCode(
            report.code.isEmpty ? " " : report.code, language: .python, theme: theme, fontSize: 9.5, lineNumbers: true))
        add("\n" + report.footer + "\n", .systemFont(ofSize: 8), muted, spacing: 18)
        return result
    }
}
