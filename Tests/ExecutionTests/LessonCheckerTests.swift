import Foundation
import Testing
@testable import Execution

@Suite("LessonChecker — décodage")
struct LessonCheckerParsingTests {
    @Test func readsEvents() {
        var collected = LessonChecker.Collected()
        collected.read("texte ordinaire")
        collected.read("\u{1E}BCLESSON {\"e\":\"check\",\"index\":0,\"passed\":true}")
        collected.read("\u{1E}BCLESSON {\"e\":\"check\",\"index\":1,\"passed\":false}")
        collected.read("\u{1E}BCLESSON {\"e\":\"check\",\"index\":2,\"passed\":false,\"error\":\"NameError: x\"}")
        collected.read("\u{1E}BCLESSON {\"e\":\"done\",\"output\":\"21\\n\"}")
        #expect(collected.outcomes == [0: .passed, 1: .failed, 2: .error("NameError: x")])
        #expect(collected.output == "21\n")
        #expect(collected.done)
    }

    @Test func allPassedNeedsACleanRun() {
        #expect(LessonCheckResult(outcomes: [.passed, .passed]).allPassed)
        #expect(!LessonCheckResult(outcomes: [.passed, .failed]).allPassed)
        #expect(!LessonCheckResult(outcomes: [.passed], timedOut: true).allPassed)
        #expect(!LessonCheckResult(outcomes: [.passed], error: .init(message: "x", line: 1)).allPassed)
        #expect(LessonCheckResult(outcomes: [.passed, .error("e"), .failed]).passedCount == 1)
    }
}

@Suite("LessonChecker — vrai Python", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct LessonCheckerLiveTests {
    let checker = LessonChecker(interpreter: PythonLocator.defaultInterpreter()!, timeout: .seconds(4))

    @Test func passesAndFailsChecks() async {
        let source = """
        width = 3
        height = 7
        area = width * height
        print("Aire :", area)
        """
        let result = await checker.check(source: source, checks: [
            "area == 21", "'21' in output", "area == 22", "undefined_name == 1", "'width' in __source__",
        ])
        #expect(result.failure == nil)
        #expect(result.error == nil)
        #expect(result.outputContains("Aire : 21"))
        #expect(result.outcomes[0] == .passed)
        #expect(result.outcomes[1] == .passed)
        #expect(result.outcomes[2] == .failed)
        if case .error(let message) = result.outcomes[3] {
            #expect(message.hasPrefix("NameError"))
        } else {
            Issue.record("attendu une erreur, obtenu \(result.outcomes[3])")
        }
        #expect(result.outcomes[4] == .passed)
        #expect(!result.allPassed)
    }

    @Test func reportsSyntaxErrorWithLine() async {
        let result = await checker.check(source: "x = 1\nif x = 2:\n    pass\n", checks: ["x == 1"])
        #expect(result.error?.message.hasPrefix("SyntaxError") == true)
        #expect(result.error?.line == 2)
        #expect(result.outcomes == [.notRun])
    }

    @Test func reportsRuntimeErrorLine() async {
        let result = await checker.check(source: "print('avant')\nvalue = 1 / 0\n", checks: ["True"])
        #expect(result.error?.message.hasPrefix("ZeroDivisionError") == true)
        #expect(result.error?.line == 2)
        #expect(result.output == "avant\n")
        #expect(!result.allPassed)
    }

    @Test func inputDoesNotBlock() async {
        let result = await checker.check(source: "name = input('Nom ? ')\n", checks: ["True"])
        #expect(result.error?.message.hasPrefix("EOFError") == true)
        #expect(!result.timedOut)
    }

    @Test func infiniteLoopTimesOut() async {
        let quick = LessonChecker(interpreter: PythonLocator.defaultInterpreter()!, timeout: .seconds(1.5))
        let start = ContinuousClock.now
        let result = await quick.check(source: "while True:\n    pass\n", checks: ["True"])
        #expect(result.timedOut)
        #expect(!result.allPassed)
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}

private extension LessonCheckResult {
    func outputContains(_ text: String) -> Bool { output.contains(text) }
}
