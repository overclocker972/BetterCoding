import AppKit
import Core
import Foundation
import Testing
@testable import Workbench

/// Capture stylée : choix des lignes et image PNG.
@MainActor
@Suite("Capture stylée du code")
struct CodeSnapshotTests {
    let code = "import os\n\ndef main():\n    print(os.getcwd())\n    return 0\n"

    func document() -> EditorDocument {
        EditorDocument(id: UUID(), url: URL(fileURLWithPath: "/tmp/demo.py"), text: code)
    }

    @Test func selectionGivesTheTouchedLines() {
        let model = SnapshotModel()
        let start = (code as NSString).range(of: "print").location
        let state = EditorViewState(selectionLocation: start, selectionLength: 3, line: 4, scrollY: 0)
        model.present(document(), viewState: state, preset: .ocean)
        #expect(model.isPresented)
        #expect(model.code == "print(os.getcwd())")
        #expect(model.firstLine == 4)
        #expect(model.fileName == "demo.py")
        #expect(model.language == .python)
        #expect(model.preset == .ocean)
    }

    @Test func noSelectionTakesTheWholeFile() {
        let model = SnapshotModel()
        model.present(document(), viewState: nil, preset: .nebula)
        #expect(model.firstLine == 1)
        #expect(model.code == "import os\n\ndef main():\n    print(os.getcwd())\n    return 0")
    }

    @Test func imageIsARealPNG() throws {
        let model = SnapshotModel()
        model.present(document(), viewState: nil, preset: .sunset)
        let data = try #require(model.pngData(scale: 1))
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        let image = try #require(NSBitmapImageRep(data: data))
        // Marge 48 de chaque côté + le code : bien plus grand que la marge seule.
        #expect(image.pixelsWide > 200)
        #expect(image.pixelsHigh > 150)
        let small = try #require(model.pngData(scale: 1))
        let big = try #require(model.pngData(scale: 2))
        #expect(NSBitmapImageRep(data: big)!.pixelsWide == 2 * NSBitmapImageRep(data: small)!.pixelsWide)
    }

    @Test func lineNumbersStartAtTheFirstShownLine() {
        let string = CodeExportPanels.attributedCode("a\nb", language: .plain, theme: .dark, fontSize: 12,
                                                     lineNumbers: true, firstLine: 9)
        #expect(string.string == " 9  a\n10  b")
    }
}
