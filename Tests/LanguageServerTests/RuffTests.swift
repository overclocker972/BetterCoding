import Foundation
@testable import LanguageServer
import Testing

@Suite struct RuffDecodingTests {
    @Test func convertsColumnsToUTF16AndSkipsSyntaxErrors() {
        // « é » = 1 unité UTF-16, « 😀 » = 2 : la colonne ruff (caractères, à partir de 1) doit suivre.
        let source = "s = \"é😀\"; import os\nundefined_name\n"
        let json = """
        [
          {"code": "F401", "message": "`os` imported but unused",
           "location": {"row": 1, "column": 18}, "end_location": {"row": 1, "column": 20}},
          {"code": "F821", "message": "Undefined name `undefined_name`",
           "location": {"row": 2, "column": 1}, "end_location": {"row": 2, "column": 15}},
          {"code": "invalid-syntax", "message": "boom",
           "location": {"row": 1, "column": 1}, "end_location": {"row": 1, "column": 2}}
        ]
        """
        let diagnostics = RuffTool.diagnostics(fromJSON: Data(json.utf8), source: source)
        #expect(diagnostics.count == 2)
        let unused = diagnostics.first { $0.message.contains("F401") }
        #expect(unused?.severity == .warning)
        #expect(unused?.source == "ruff")
        #expect(unused?.range.start.line == 0)
        #expect(unused?.range.start.character == 18)   // 17 caractères, dont l'émoji compté 2 fois
        #expect(unused?.range.end.character == 20)
        let undefined = diagnostics.first { $0.message.contains("F821") }
        #expect(undefined?.severity == .error)
        #expect(undefined?.range.start.line == 1)
        #expect(undefined?.range.start.character == 0)
    }

    @Test func severityByCode() {
        #expect(RuffTool.severity(code: "F821") == .error)
        #expect(RuffTool.severity(code: "E999") == .error)
        #expect(RuffTool.severity(code: "F401") == .warning)
        #expect(RuffTool.severity(code: "E501") == .warning)
    }

    @Test func badJSONGivesNothing() {
        #expect(RuffTool.diagnostics(fromJSON: Data("oops".utf8), source: "").isEmpty)
    }
}

/// Vrai ruff du Python embarqué (ignoré s'il manque).
@Suite struct RuffLiveTests {
    static var tool: RuffTool? {
        guard let path = ProcessInfo.processInfo.environment["BC_PYTHON"] else { return nil }
        return RuffTool.locate(python: URL(fileURLWithPath: path))
    }

    static let file = FileManager.default.temporaryDirectory.appendingPathComponent("bc_ruff_test.py")

    @Test(.enabled(if: tool != nil), .timeLimit(.minutes(1)))
    func formatsCode() async throws {
        let tool = try #require(Self.tool)
        let result = await tool.transform("x=1\ndef f( a ):\n  return a+ 1\n", fileURL: Self.file, action: .format)
        #expect(result == "x = 1\n\n\ndef f(a):\n    return a + 1\n")
    }

    @Test(.enabled(if: tool != nil), .timeLimit(.minutes(1)))
    func formatRefusesBrokenSyntax() async throws {
        let tool = try #require(Self.tool)
        #expect(await tool.transform("def f(:\n", fileURL: Self.file, action: .format) == nil)
    }

    @Test(.enabled(if: tool != nil), .timeLimit(.minutes(1)))
    func checksAndFixes() async throws {
        let tool = try #require(Self.tool)
        let diagnostics = try #require(await tool.check("import os\n", fileURL: Self.file))
        #expect(diagnostics.contains { $0.message.contains("F401") })
        let fixed = await tool.transform("import os\nprint(1)\n", fileURL: Self.file, action: .fix)
        #expect(fixed == "print(1)\n")
    }
}
