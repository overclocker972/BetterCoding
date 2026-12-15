import AppKit
import Core
import Foundation
import PDFKit
import Testing
@testable import Workbench

/// Export PDF et texte coloré (Fichier > Exporter).
@MainActor
@Suite("Export — PDF et texte coloré")
struct CodeExportPanelsTests {
    @Test func longCodeMakesAPaginatedPDF() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let code = (1...200).map { "def f\($0)(x):  # ligne \($0)\n    return x * \($0)" }.joined(separator: "\n")
        try CodeExportPanels.writePDF(title: "long.py", text: code, language: .python, to: url)
        let data = try Data(contentsOf: url)
        #expect(data.starts(with: Array("%PDF".utf8)))
        let pdf = try #require(PDFDocument(url: url))
        #expect(pdf.pageCount > 1)
        let text = pdf.string ?? ""
        #expect(text.contains("long.py"))
        #expect(text.contains("ligne 200"))
    }

    @Test func attributedCodeKeepsTextAndColors() {
        let string = CodeExportPanels.attributedCode("if x:\n    pass", language: .python, theme: .light,
                                                     fontSize: 12, lineNumbers: true)
        #expect(string.string == "1  if x:\n2      pass")
        let color = string.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor
        #expect(color == NSColor(hex: CodeTheme.light.color(for: .keyword)))
        let plain = CodeExportPanels.attributedCode("a", language: .plain, theme: .dark, fontSize: 12, lineNumbers: false)
        #expect(plain.string == "a")
    }
}
