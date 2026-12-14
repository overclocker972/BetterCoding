import Foundation
import Testing
@testable import Core

@Suite("Notebooks Jupyter")
struct NotebookTests {
    private let sample = """
    {
     "cells": [
      {
       "cell_type": "markdown",
       "id": "intro",
       "metadata": {"tags": ["titre"]},
       "source": ["# Titre\\n", "Du texte"]
      },
      {
       "cell_type": "code",
       "execution_count": 3,
       "id": "calc",
       "metadata": {},
       "outputs": [
        {"output_type": "stream", "name": "stdout", "text": ["a\\n", "b\\n"]},
        {"output_type": "execute_result", "execution_count": 3, "metadata": {},
         "data": {"text/plain": ["42"]}},
        {"output_type": "display_data", "metadata": {"image/png": {"width": 10}},
         "data": {"image/png": "iVBORw0KGgo=\\n", "text/plain": "<Figure>"}},
        {"output_type": "error", "ename": "ValueError", "evalue": "non", "traceback": ["l1", "l2"]},
        {"output_type": "widget_futur", "payload": 7}
       ],
       "source": "x = 6 * 7\\nx"
      }
     ],
     "metadata": {"kernelspec": {"name": "python3", "language": "python"}, "custom": true},
     "nbformat": 4,
     "nbformat_minor": 5,
     "worksheets_unknown": [1, 2.5]
    }
    """

    @Test func parsesCellsAndOutputs() throws {
        let notebook = try Notebook(json: sample)
        #expect(notebook.cells.count == 2)
        #expect(notebook.language == "python")

        let markdown = notebook.cells[0]
        #expect(markdown.kind == .markdown)
        #expect(markdown.id == "intro")
        #expect(markdown.source == "# Titre\nDu texte")

        let code = notebook.cells[1]
        #expect(code.kind == .code)
        #expect(code.source == "x = 6 * 7\nx")
        #expect(code.executionCount == 3)
        #expect(code.outputs.count == 5)
        #expect(code.outputs[0].kind == .stream(name: "stdout", text: "a\nb\n"))
        #expect(code.outputs[1].text(for: "text/plain") == "42")
        #expect(code.outputs[2].imageData(for: "image/png") != nil)
        #expect(code.outputs[3].kind == .error(name: "ValueError", value: "non", traceback: ["l1", "l2"]))
        if case .other = code.outputs[4].kind {} else { Issue.record("sortie inconnue perdue") }
    }

    @Test func roundTripKeepsEverything() throws {
        let notebook = try Notebook(json: sample)
        let again = try Notebook(json: notebook.jsonText())
        #expect(again == notebook)
        let text = notebook.jsonText()
        #expect(text.contains("\"worksheets_unknown\""))
        #expect(text.contains("\"custom\" : true"))
        #expect(text.contains("\"payload\" : 7"))
        #expect(text.contains("\"tags\""))
    }

    @Test func writesSourceAsLines() throws {
        var notebook = Notebook(cells: [NotebookCell(kind: .code, source: "a = 1\nb = 2", id: "c1")])
        notebook.cells[0].outputs = [.stream("stdout", "x\n")]
        let data = try #require(notebook.jsonText().data(using: .utf8))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cells = try #require(root["cells"] as? [[String: Any]])
        #expect(cells[0]["source"] as? [String] == ["a = 1\n", "b = 2"])
        #expect(cells[0]["id"] as? String == "c1")
        #expect(cells[0]["execution_count"] is NSNull)
        #expect(root["nbformat"] as? Int == 4)
    }

    @Test func markdownCellsHaveNoOutputs() throws {
        let notebook = Notebook(cells: [NotebookCell(kind: .markdown, source: "Bonjour")])
        let text = notebook.jsonText()
        #expect(!text.contains("outputs"))
        #expect(!text.contains("execution_count"))
    }

    @Test func missingOrDuplicateIDsAreReplaced() throws {
        let json = """
        {"cells": [
          {"cell_type": "code", "source": "", "metadata": {}, "outputs": [], "execution_count": null},
          {"cell_type": "code", "id": "same", "source": "", "metadata": {}, "outputs": [], "execution_count": null},
          {"cell_type": "code", "id": "same", "source": "", "metadata": {}, "outputs": [], "execution_count": null}
        ], "metadata": {}, "nbformat": 4, "nbformat_minor": 4}
        """
        let notebook = try Notebook(json: json)
        let ids = notebook.cells.map(\.id)
        #expect(Set(ids).count == 3)
        #expect(ids.allSatisfy { !$0.isEmpty })
        // Format 4.4 : pas d'id écrit dans le fichier.
        #expect(!notebook.jsonText().contains("\"id\""))
    }

    @Test func rejectsBadFiles() {
        #expect(throws: Notebook.ParseError.invalidJSON) { try Notebook(json: "{pas du json") }
        #expect(throws: Notebook.ParseError.notANotebook) { try Notebook(json: "{\"a\": 1}") }
        #expect(throws: Notebook.ParseError.unsupportedFormat(3)) {
            try Notebook(json: "{\"cells\": [], \"nbformat\": 3}")
        }
    }

    @Test func emptyNotebookIsValid() throws {
        let notebook = Notebook.empty()
        #expect(notebook.cells.count == 1)
        #expect(notebook.cells[0].kind == .code)
        let again = try Notebook(json: notebook.jsonText())
        #expect(again.language == "python")
        #expect(again.cells.map(\.id) == notebook.cells.map(\.id))
    }

    @Test func clearOutputsResetsCounts() throws {
        var notebook = try Notebook(json: sample)
        notebook.clearAllOutputs()
        #expect(notebook.cells[1].outputs.isEmpty)
        #expect(notebook.cells[1].executionCount == nil)
    }

    @Test func linesKeepWindowsEndings() {
        #expect(NotebookJSON.lines("a\r\nb") == .array([.string("a\r\n"), .string("b")]))
        #expect(NotebookJSON.lines("") == .array([]))
    }

    @Test func tracebackLosesColors() {
        let output = NotebookOutput(.error(
            name: "ZeroDivisionError",
            value: "division by zero",
            traceback: ["\u{1B}[0;31mZeroDivisionError\u{1B}[0m: division by zero", "ligne 2"]
        ))
        #expect(output.errorText == "ZeroDivisionError: division by zero\nligne 2")
        #expect(NotebookOutput(.error(name: "E", value: "v", traceback: [])).errorText == "E: v")
        #expect(NotebookOutput.strippingANSI("sans code") == "sans code")
    }
}
