import Foundation
import Testing
import Core
import Execution
@testable import Workbench

/// Exécution des cellules depuis l'éditeur de notebook, avec un vrai noyau Python.
@MainActor
@Suite("Exécution des notebooks", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct NotebookExecutionTests {
    /// Un éditeur chargé avec ces cellules de code ; `written` reçoit le JSON écrit.
    @MainActor
    final class Harness {
        var written = ""
        let editor: NotebookEditor
        let folder: URL

        init(_ sources: [String], language: String = "python") {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("bc-nb-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var notebook = Notebook.empty(language: language)
            notebook.cells = sources.map { NotebookCell(kind: .code, source: $0) }
            let box = Box()
            editor = NotebookEditor(documentID: UUID()) { box.text = $0 }
            box.owner = self
            let folder = folder
            editor.makeKernel = {
                PythonKernel(interpreter: PythonLocator.defaultInterpreter()!, workingDirectory: folder, sandboxed: true)
            }
            editor.sync(text: notebook.jsonText())
        }

        var cells: [NotebookCell] { editor.notebook?.cells ?? [] }

        func stdout(_ index: Int) -> String {
            cells[index].outputs.compactMap { if case .stream("stdout", let text) = $0.kind { text } else { nil } }.joined()
        }

        /// Attend que la condition soit vraie (10 s au plus).
        func wait(until condition: () -> Bool) async {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(25)) }
        }

        func finish() {
            editor.shutdownKernel()
            try? FileManager.default.removeItem(at: folder)
        }

        @MainActor
        final class Box {
            weak var owner: Harness?
            var text: String {
                get { owner?.written ?? "" }
                set { owner?.written = newValue }
            }
        }
    }

    @Test func runAllFillsOutputsAndCounts() async {
        let h = Harness(["x = 2\nprint('a')\nprint('b')", "x * 21"])
        defer { h.finish() }
        h.editor.runAll()
        #expect(h.editor.isBusy)
        #expect(h.editor.hasKernel)
        await h.wait { !h.editor.isBusy }
        #expect(h.cells[0].executionCount == 1)
        // Les deux print sont réunis dans une seule sortie, comme dans Jupyter.
        #expect(h.cells[0].outputs.count == 1)
        #expect(h.stdout(0) == "a\nb\n")
        #expect(h.cells[1].executionCount == 2)
        #expect(h.cells[1].outputs.first?.text(for: "text/plain") == "42")
        h.editor.flush()
        #expect(h.written.contains("\"execution_count\" : 2"))
    }

    @Test func errorCancelsFollowingCells() async {
        let h = Harness(["print('avant')", "1 / 0", "print('jamais')"])
        defer { h.finish() }
        h.editor.runAll()
        await h.wait { !h.editor.isBusy }
        #expect(h.stdout(0) == "avant\n")
        #expect(h.cells[1].outputs.contains { if case .error(let name, _, _) = $0.kind { name == "ZeroDivisionError" } else { false } })
        #expect(h.cells[2].outputs.isEmpty)
        #expect(h.cells[2].executionCount == nil)
        #expect(h.editor.cellNotes[h.cells[2].id] == .cancelled)
    }

    @Test func rerunReplacesOldOutputs() async {
        let h = Harness(["print('un')"])
        defer { h.finish() }
        let id = h.cells[0].id
        h.editor.run([id])
        await h.wait { !h.editor.isBusy }
        h.editor.setSource("print('deux')", of: id)
        h.editor.run([id])
        await h.wait { !h.editor.isBusy }
        #expect(h.stdout(0) == "deux\n")
        #expect(h.cells[0].executionCount == 2)
    }

    @Test func inputRequestIsAnswered() async {
        let h = Harness(["nom = input('Nom ? ')\nprint('Salut', nom)"])
        defer { h.finish() }
        h.editor.runAll()
        await h.wait { h.editor.inputRequest != nil }
        #expect(h.editor.inputRequest?.prompt == "Nom ? ")
        #expect(h.editor.inputRequest?.cellID == h.cells[0].id)
        h.editor.provideInput("Ana")
        #expect(h.editor.inputRequest == nil)
        await h.wait { !h.editor.isBusy }
        #expect(h.stdout(0).contains("Salut Ana"))
    }

    @Test func interruptStopsLoopAndKeepsVariables() async {
        let h = Harness(["y = 7", "import time\nwhile True: time.sleep(0.05)", "y + 1"])
        defer { h.finish() }
        h.editor.run([h.cells[0].id])
        h.editor.run([h.cells[1].id])
        await h.wait { h.cells[0].executionCount != nil }
        try? await Task.sleep(for: .milliseconds(300))
        h.editor.interrupt()
        await h.wait { !h.editor.isBusy }
        #expect(h.cells[1].outputs.contains { if case .error(let name, _, _) = $0.kind { name == "KeyboardInterrupt" } else { false } })
        h.editor.run([h.cells[2].id])
        await h.wait { !h.editor.isBusy }
        #expect(h.cells[2].outputs.first?.text(for: "text/plain") == "8")
    }

    @Test func restartForgetsVariables() async {
        let h = Harness(["z = 1", "z"])
        defer { h.finish() }
        h.editor.run([h.cells[0].id])
        await h.wait { !h.editor.isBusy }
        h.editor.restartKernel()
        #expect(!h.editor.hasKernel)
        h.editor.run([h.cells[1].id])
        await h.wait { !h.editor.isBusy }
        #expect(h.cells[1].outputs.contains { if case .error(let name, _, _) = $0.kind { name == "NameError" } else { false } })
        #expect(h.cells[1].executionCount == 1)
    }

    @Test func workingDirectoryIsNotebookFolder() async {
        let h = Harness(["import os\nprint(os.path.realpath(os.getcwd()))"])
        defer { h.finish() }
        h.editor.runAll()
        await h.wait { !h.editor.isBusy }
        #expect(h.stdout(0).hasSuffix(h.folder.lastPathComponent + "\n"))
    }

    @Test func otherLanguagesDoNotRun() {
        let h = Harness(["println(1)"], language: "julia")
        defer { h.finish() }
        #expect(!h.editor.canRun)
        h.editor.runAll()
        #expect(!h.editor.isBusy)
        #expect(!h.editor.hasKernel)
    }

    @Test func missingPythonIsReported() {
        let h = Harness(["1"])
        defer { h.finish() }
        h.editor.makeKernel = { nil }
        h.editor.runAll()
        #expect(h.editor.pythonMissing)
        #expect(!h.editor.isBusy)
    }

    @Test func streamsOfSameNameAreMerged() {
        var outputs: [NotebookOutput] = []
        NotebookEditor.append(.stream("stdout", "a"), to: &outputs)
        NotebookEditor.append(.stream("stdout", "b"), to: &outputs)
        NotebookEditor.append(.stream("stderr", "c"), to: &outputs)
        NotebookEditor.append(.stream("stdout", "d"), to: &outputs)
        #expect(outputs == [.stream("stdout", "ab"), .stream("stderr", "c"), .stream("stdout", "d")])
    }
}
