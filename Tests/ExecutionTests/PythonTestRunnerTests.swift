import Foundation
import Testing
@testable import Execution

@Suite("PythonTestRunner — décodage")
struct PythonTestRunnerParseTests {
    @Test func plainLineIsOutput() {
        #expect(PythonTestRunner.parse("1 passed in 0.01s") == [.output("1 passed in 0.01s")])
    }

    @Test func ignoresProgressBeforeMarker() {
        let line = ".F" + PythonTestRunner.marker
            + #"{"e":"result","nodeid":"test_a.py::test_x","file":"/p/test_a.py","line":3,"outcome":"failed","message":"assert 1 == 2","details":"E  assert 1 == 2","duration":0.002}"#
        let events = PythonTestRunner.parse(line)
        #expect(events.count == 1)
        guard case .result(let result) = events.first else {
            Issue.record("résultat attendu")
            return
        }
        #expect(result.nodeID == "test_a.py::test_x")
        #expect(result.name == "test_x")
        #expect(result.file == "/p/test_a.py")
        #expect(result.line == 3)
        #expect(result.outcome == .failed)
        #expect(result.outcome.isFailure)
        #expect(result.message == "assert 1 == 2")
    }

    @Test func decodesControlEvents() {
        #expect(PythonTestRunner.parse(PythonTestRunner.marker + #"{"e":"collected","count":4}"#) == [.collected(4)])
        #expect(PythonTestRunner.parse(PythonTestRunner.marker + #"{"e":"missing"}"#) == [.pytestMissing])
        #expect(PythonTestRunner.parse(PythonTestRunner.marker + #"{"e":"done","exit":1}"#) == [.finished(1)])
        #expect(PythonTestRunner.parse(PythonTestRunner.marker + "{pas du json").isEmpty)
    }

    @Test func mergeKeepsWorstOutcome() {
        let passed = TestResult(nodeID: "t.py::a", file: nil, line: nil, outcome: .passed)
        let error = TestResult(nodeID: "t.py::a", file: nil, line: nil, outcome: .error, message: "teardown")
        #expect(passed.merged(with: error).outcome == .error)
        #expect(error.merged(with: passed).outcome == .error)
        #expect(TestResult(nodeID: "t.py", file: nil, line: nil, outcome: .error).name == "t.py")
    }
}

@Suite("PythonTestRunner — vrai pytest", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct PythonTestRunnerLiveTests {
    @Test func runsProjectTests() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "bc-pytest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try """
        import pytest
        from calc import add

        def test_ok():
            assert add(2, 3) == 5

        def test_bad():
            assert add(2, 2) == 5

        @pytest.mark.skip(reason="plus tard")
        def test_later():
            pass
        """.write(to: folder.appending(path: "test_calc.py"), atomically: true, encoding: .utf8)
        try "def add(a, b):\n    return a + b\n".write(to: folder.appending(path: "calc.py"), atomically: true, encoding: .utf8)

        let runner = PythonTestRunner(interpreter: PythonLocator.defaultInterpreter()!)
        var results: [String: TestResult] = [:]
        var collected: Int?
        var exit: Int32?
        var missing = false
        for await event in runner.run(in: folder) {
            switch event {
            case .result(let result): results[result.name] = result
            case .collected(let count): collected = count
            case .finished(let code): exit = code
            case .pytestMissing: missing = true
            case .failed(let message): Issue.record("échec : \(message)")
            case .output: break
            }
        }
        if missing { return } // pytest absent de cet interpréteur : rien d'autre à vérifier.
        #expect(collected == 3)
        #expect(exit == 1)
        #expect(results["test_ok"]?.outcome == .passed)
        #expect(results["test_bad"]?.outcome == .failed)
        #expect(results["test_bad"]?.line == 7)
        #expect(results["test_bad"]?.file?.hasSuffix("test_calc.py") == true)
        #expect(results["test_later"]?.outcome == .skipped)
        #expect(results["test_later"]?.message.contains("plus tard") == true)
    }
}
