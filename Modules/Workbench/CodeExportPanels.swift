import AppKit
import Core
import UniformTypeIdentifiers

/// Export du fichier ouvert : page HTML colorée ou PDF (Fichier > Exporter, palette).
@MainActor
enum CodeExportPanels {
    /// Thème qui suit l'apparence de l'application (pour le HTML).
    static var currentTheme: CodeTheme {
        NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }

    static func exportHTML(_ document: EditorDocument) {
        guard let url = askDestination(for: document, type: .html, extension: "html") else { return }
        let html = CodeExport.htmlDocument(title: document.name, text: document.text,
                                           language: SyntaxLanguage(fileName: document.name), theme: currentTheme)
        do {
            try Data(html.utf8).write(to: url, options: .atomic)
        } catch {
            fail(error)
        }
    }

    static func exportPDF(_ document: EditorDocument) {
        guard let url = askDestination(for: document, type: .pdf, extension: "pdf") else { return }
        do {
            try writePDF(title: document.name, text: document.text,
                         language: SyntaxLanguage(fileName: document.name), to: url)
        } catch {
            fail(error)
        }
    }

    // MARK: - PDF

    enum ExportError: LocalizedError {
        case pdfFailed
        var errorDescription: String? { L("export.error.pdf") }
    }

    /// Écrit un PDF A4 (thème clair, numéros de ligne), coupé en pages automatiquement.
    static func writePDF(title: String, text: String, language: SyntaxLanguage, to url: URL,
                         theme: CodeTheme = .light) throws {
        try writePDF(attributedDocument(title: title, text: text, language: language, theme: theme),
                     background: NSColor(hex: theme.background), to: url)
    }

    /// Écrit un texte mis en forme dans un PDF A4.
    static func writePDF(_ content: NSAttributedString, background: NSColor, to url: URL) throws {
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        info.topMargin = 40; info.bottomMargin = 40; info.leftMargin = 40; info.rightMargin = 40
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url

        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.backgroundColor = background
        view.drawsBackground = true
        view.textStorage?.setAttributedString(content)
        view.sizeToFit()
        if let container = view.textContainer, let manager = view.layoutManager {
            manager.ensureLayout(for: container)
            let used = manager.usedRect(for: container)
            view.setFrameSize(NSSize(width: width, height: ceil(used.height) + 4))
        }

        try? FileManager.default.removeItem(at: url)
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run(), FileManager.default.fileExists(atPath: url.path) else { throw ExportError.pdfFailed }
    }

    /// Titre + code coloré, prêt pour un NSTextView (PDF) ou un `Text` SwiftUI.
    static func attributedDocument(title: String?, text: String, language: SyntaxLanguage, theme: CodeTheme,
                                   fontSize: CGFloat = 9.5, lineNumbers: Bool = true) -> NSAttributedString {
        let result = NSMutableAttributedString()
        if let title {
            result.append(NSAttributedString(string: title + "\n\n", attributes: [
                .font: NSFont.systemFont(ofSize: fontSize + 5, weight: .semibold),
                .foregroundColor: NSColor(hex: theme.foreground),
            ]))
        }
        result.append(attributedCode(text, language: language, theme: theme, fontSize: fontSize, lineNumbers: lineNumbers))
        return result
    }

    static func attributedCode(_ text: String, language: SyntaxLanguage, theme: CodeTheme,
                               fontSize: CGFloat, lineNumbers: Bool, firstLine: Int = 1) -> NSAttributedString {
        let regular = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
        let italic = NSFontManager.shared.convert(regular, toHaveTrait: .italicFontMask)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.15
        let lines = CodeExport.lines(of: text, language: language)
        let width = String(firstLine + lines.count - 1).count
        let result = NSMutableAttributedString()
        for (index, segments) in lines.enumerated() {
            if lineNumbers {
                let number = String(firstLine + index)
                let padded = String(repeating: " ", count: width - number.count) + number + "  "
                result.append(NSAttributedString(string: padded, attributes: [
                    .font: regular, .foregroundColor: NSColor(hex: theme.lineNumber), .paragraphStyle: paragraph,
                ]))
            }
            for segment in segments {
                let font: NSFont = switch segment.kind {
                case .comment: italic
                case .keyword, .heading: bold
                default: regular
                }
                result.append(NSAttributedString(string: segment.text, attributes: [
                    .font: font, .foregroundColor: NSColor(hex: theme.color(for: segment.kind)), .paragraphStyle: paragraph,
                ]))
            }
            if index < lines.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: [.font: regular, .paragraphStyle: paragraph]))
            }
        }
        return result
    }

    // MARK: - Fenêtres

    static func askDestination(for document: EditorDocument, type: UTType, extension ext: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = document.url.deletingPathExtension().lastPathComponent + "." + ext
        panel.directoryURL = document.url.deletingLastPathComponent()
        panel.message = L("export.panel.message")
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    static func fail(_ error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("export.error.title")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

extension NSColor {
    /// Couleur sRGB depuis `0xRRGGBB`.
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
