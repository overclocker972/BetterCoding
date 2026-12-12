import Foundation
import Testing
@testable import Execution

/// Débogueur pas à pas : vrai processus Python, ordres envoyés sur stdin.
@Suite("Débogueur Python", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct DebuggerTests {
    let runner = PythonRunner(interpreter: PythonLocator.defaultInterpreter()!)
    let program = """
    def square(n):
        r = n * n
        return r

    total = 1
    total += square(2)
    print("total", total)
    """

    /// Lance le programme et répond à chaque pause avec l'ordre suivant de `commands`.
    func debug(
        _ code: String, breakpoints: Set<Int>, stopOnEntry: Bool = false, commands: [DebugCommand]
    ) async -> (pauses: [DebugPause], output: PythonRunOutput) {
        let request = PythonRunRequest(code: code, workingDirectory: FileManager.default.temporaryDirectory)
        let session = runner.debug(request, breakpoints: breakpoints, stopOnEntry: stopOnEntry)
        var output = PythonRunOutput()
        var pauses: [DebugPause] = []
        var remaining = commands[...]
        for await event in session.events {
            output.apply(event)
            if case .message(.paused(let pause)) = event {
                pauses.append(pause)
                session.send(remaining.popFirst() ?? .stop)
            }
        }
        return (pauses, output)
    }

    @Test func pausesAtBreakpointWithVariables() async {
        let result = await debug(program, breakpoints: [6], commands: [.resume])
        let lines = result.pauses.map(\.line)
        #expect(lines == [6])
        let first = result.pauses.first
        #expect(first?.locals.contains { $0.name == "total" && $0.repr == "1" } == true)
        #expect(result.output.stdout == "total 5\n")
        #expect(result.output.exit == .exited(0))
    }

    @Test func stepsIntoOverAndOut() async {
        let result = await debug(program, breakpoints: [6], commands: [.stepInto, .stepOver, .stepOut, .resume])
        let lines = result.pauses.map(\.line)
        #expect(lines == [6, 2, 3, 7])
        let inside = result.pauses.count > 1 ? result.pauses[1] : nil
        #expect(inside?.function == "square")
        #expect(inside?.stack.map(\.name) == ["square", "<module>"])
        #expect(inside?.locals.contains { $0.name == "n" && $0.repr == "2" } == true)
        #expect(inside?.globals.contains { $0.name == "total" } == true)
        #expect(result.output.stdout == "total 5\n")
    }

    @Test func stopEndsTheProgramEarly() async {
        let result = await debug(program, breakpoints: [], stopOnEntry: true, commands: [.stop])
        let lines = result.pauses.map(\.line)
        #expect(lines == [1])
        #expect(result.output.stdout.isEmpty)
        #expect(result.output.exit == .exited(0))
    }

    @Test func breakpointsCanChangeWhilePaused() async {
        let request = PythonRunRequest(
            code: "a = 1\nb = 2\nc = 3\nd = 4", workingDirectory: FileManager.default.temporaryDirectory
        )
        let session = runner.debug(request, breakpoints: [1])
        var lines: [Int] = []
        for await event in session.events {
            if case .message(.paused(let pause)) = event {
                lines.append(pause.line)
                if lines.count == 1 {
                    session.send(.resume, breakpoints: [4])
                } else {
                    session.send(.resume)
                }
            }
        }
        #expect(lines == [1, 4])
    }

    @Test func reportsExceptionsWithoutDebuggerFrames() async {
        let result = await debug("x = 1\ny = x / 0", breakpoints: [], stopOnEntry: true, commands: [.resume])
        #expect(result.output.exception?.name == "ZeroDivisionError")
        #expect(result.output.exception?.line == 2)
        #expect(result.output.exception?.traceback.contains("bdb") == false)
    }
}
