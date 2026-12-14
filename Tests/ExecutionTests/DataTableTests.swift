import Foundation
import Testing
@testable import Execution

@Suite("Tableaux de données")
struct DataTableTests {
    let sample = DataTable(
        columns: ["nom", "âge"], kinds: [.text, .number], index: ["0", "1", "2", "3"],
        rows: [["Léa", "12"], ["Tom", "9"], ["Zoé", ""], ["Ana", "100"]],
        totalRows: 1000, totalColumns: 2
    )

    @Test func decodesVariableWithTable() throws {
        let json = #"{"type":"variables","items":[{"name":"df","type":"DataFrame","repr":"…","table":{"columns":["a","b"],"kinds":["number","weird"],"index":["0"],"rows":[["1","x"]],"total_rows":10,"total_columns":2}},{"name":"x","type":"int","repr":"1"}]}"#
        let message = try JSONDecoder().decode(RuntimeMessage.self, from: Data(json.utf8))
        guard case .variables(let items) = message else { Issue.record("mauvais message"); return }
        #expect(items.count == 2)
        let table = try #require(items[0].table)
        #expect(table.columns == ["a", "b"])
        #expect(table.kinds == [.number, .text])
        #expect(table.totalRows == 10)
        #expect(table.isTruncated)
        #expect(table.shapeText == "10 × 2")
        #expect(items[1].table == nil)
    }

    @Test func sortsNumbersNumericallyAndEmptyLast() {
        #expect(sample.sortedRowIndices(by: 1, ascending: true) == [1, 0, 3, 2])
        #expect(sample.sortedRowIndices(by: 1, ascending: false) == [3, 0, 1, 2])
        #expect(sample.sortedRowIndices(by: 0, ascending: true) == [3, 0, 1, 2])
    }

    @Test func searchMatchesCellsAndIndex() {
        #expect(sample.rowIndices(matching: "zo") == [2])
        #expect(sample.rowIndices(matching: "3") == [3])
        #expect(sample.rowIndices(matching: "  ") == [0, 1, 2, 3])
    }

    @Test func statsIgnoreMissingCells() throws {
        let stats = try #require(sample.stats(column: 1))
        #expect(stats.count == 3)
        #expect(stats.missing == 1)
        #expect(stats.min == 9)
        #expect(stats.max == 100)
        #expect(abs(stats.mean - 121.0 / 3) < 1e-9)
        #expect(sample.stats(column: 0) == nil)
    }

    @Test func csvQuotesSpecialCharacters() {
        let table = DataTable(columns: ["a", "b"], rows: [["1,5", "dit \"oui\""], ["2"]])
        #expect(table.csv() == "a,b\n\"1,5\",\"dit \"\"oui\"\"\"\n2,\n")
        #expect(sample.csv(rows: [1]) == ",nom,âge\n1,Tom,9\n")
    }
}

/// Bout en bout : les variables en tableau sont décrites par le runtime.
@Suite("Tableaux du runtime", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct RuntimeTableTests {
    let runner = PythonRunner(interpreter: PythonLocator.defaultInterpreter()!)

    func run(_ code: String) async -> PythonRunOutput {
        var output = PythonRunOutput()
        let request = PythonRunRequest(code: code, safeMode: true, timeout: .seconds(60),
                                       workingDirectory: FileManager.default.temporaryDirectory)
        for await event in runner.run(request) { output.apply(event) }
        return output
    }

    @Test func listsOfRowsBecomeTables() async throws {
        let output = await run("""
        points = [(1, 2), (3, 4), (5,)]
        eleves = [{"nom": "Léa", "note": 15}, {"nom": "Tom", "absent": True}]
        mot = "abc"
        """)
        let points = try #require(output.variables.first { $0.name == "points" }?.table)
        #expect(points.columns == ["0", "1"])
        #expect(points.rows == [["1", "2"], ["3", "4"], ["5", ""]])
        #expect(points.kinds == [.number, .number])
        let eleves = try #require(output.variables.first { $0.name == "eleves" }?.table)
        #expect(eleves.columns == ["nom", "note", "absent"])
        #expect(eleves.kinds == [.text, .number, .bool])
        #expect(output.variables.first { $0.name == "mot" }?.table == nil)
    }

    /// Ne tourne que si pandas est installé (Python embarqué).
    @Test func pandasDataFrameIsDescribed() async throws {
        let probe = await run("import pandas")
        guard probe.exception == nil else { return }
        let output = await run("""
        import pandas as pd
        import numpy as np
        df = pd.DataFrame({"x": np.arange(1000), "y": ["a"] * 1000, "ok": [True] * 1000})
        df.loc[3, "x"] = np.nan
        s = df["x"]
        m = np.ones((3, 2))
        """)
        #expect(output.exception == nil)
        let df = try #require(output.variables.first { $0.name == "df" }?.table)
        #expect(df.columns == ["x", "y", "ok"])
        #expect(df.kinds == [.number, .text, .bool])
        #expect(df.totalRows == 1000)
        #expect(df.rows.count == 500)
        #expect(df.cell(3, 0) == "")
        #expect(df.index?.first == "0")
        let s = try #require(output.variables.first { $0.name == "s" }?.table)
        #expect(s.columns == ["x"])
        let m = try #require(output.variables.first { $0.name == "m" }?.table)
        #expect(m.shapeText == "3 × 2")
    }
}
