import Foundation
import Testing
@testable import Execution

@Suite("Autres langages : détection et diagnostics")
struct CodeLanguageTests {
    @Test func detectsLanguageFromExtension() {
        #expect(CodeLanguage(fileName: "main.c") == .c)
        #expect(CodeLanguage(fileName: "app.JS") == .javascript)
        #expect(CodeLanguage(fileName: "a.ts") == .typescript)
        #expect(CodeLanguage(fileName: "x.swift") == .swift)
        #expect(CodeLanguage(fileName: "x.rb") == .ruby)
        #expect(CodeLanguage(fileName: "x.cpp") == .cpp)
        #expect(CodeLanguage(fileName: "x.sh") == .shell)
        #expect(CodeLanguage(fileName: "x.py") == nil)
        #expect(CodeLanguage(fileName: "page.html") == nil)
        #expect(CodeLanguage(fileName: "README") == nil)
    }

    @Test func compiledLanguagesCompileThenRun() {
        let scratch = URL(filePath: "/tmp/scratch")
        let steps = CodeLanguage.c.plan(
            source: scratch.appending(path: "main.c"), scratch: scratch,
            workingDirectory: URL(filePath: "/tmp"), tools: .shared
        )
        #expect(steps?.count == 2)
        #expect(steps?.first?.runsUserCode == false)
        #expect(steps?.last?.runsUserCode == true)
    }

    @Test func parsesClangErrors() {
        let text = """
        main.c:3:5: warning: unused variable 'x' [-Wunused-variable]
        main.c:4:12: error: use of undeclared identifier 'y'
            return y;
                   ^
        1 error generated.
        """
        let diagnostics = CodeDiagnostics.parse(text, fileName: "main.c")
        #expect(diagnostics.count == 2)
        #expect(diagnostics.first?.severity == .warning)
        let error = diagnostics.first { $0.severity == .error }
        #expect(error?.line == 4)
        #expect(error?.column == 12)
        #expect(error?.message == "use of undeclared identifier 'y'")
    }

    @Test func parsesRustErrors() {
        let text = """
        error[E0425]: cannot find value `y` in this scope
         --> main.rs:2:20
          |
        """
        let diagnostics = CodeDiagnostics.parse(text, fileName: "main.rs")
        #expect(diagnostics.first?.line == 2)
        #expect(diagnostics.first?.message == "cannot find value `y` in this scope")
    }

    @Test func parsesNodeExceptions() {
        let text = """
        /private/var/folders/x/main.js:3
        undefinedFunction();
        ^

        ReferenceError: undefinedFunction is not defined
            at Object.<anonymous> (/private/var/folders/x/main.js:3:1)
        """
        let diagnostics = CodeDiagnostics.parse(text, fileName: "main.js")
        #expect(diagnostics.first?.line == 3)
        #expect(diagnostics.first?.name == "ReferenceError")
        #expect(diagnostics.first?.message == "undefinedFunction is not defined")
    }

    @Test func parsesRubyPerlAndBash() {
        let ruby = CodeDiagnostics.parse(
            "main.rb:2:in '<main>': undefined local variable or method 'y' for main (NameError)", fileName: "main.rb"
        )
        #expect(ruby.first?.line == 2)
        let perl = CodeDiagnostics.parse("Illegal division by zero at main.pl line 5.", fileName: "main.pl")
        #expect(perl.first?.line == 5)
        #expect(perl.first?.message == "Illegal division by zero")
        let bash = CodeDiagnostics.parse("main.sh: line 7: foo: command not found", fileName: "main.sh")
        #expect(bash.first?.line == 7)
    }
}

@Suite("Autres langages : exécution réelle")
struct CodeRunnerTests {
    let runner = CodeRunner()

    func run(_ code: String, file: String, sandboxed: Bool = false) async -> PythonRunOutput {
        let request = CodeRunRequest(
            code: code, fileName: file, language: CodeLanguage(fileName: file)!,
            sandboxed: sandboxed, timeout: .seconds(20), workingDirectory: FileManager.default.temporaryDirectory
        )
        var output = PythonRunOutput()
        for await event in runner.run(request) { output.apply(event) }
        return output
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/clang")))
    func runsC() async {
        let output = await run("#include <stdio.h>\nint main(void) { printf(\"hi %d\\n\", 6 * 7); return 0; }\n", file: "main.c")
        #expect(output.stdout == "hi 42\n")
        #expect(output.exit == .exited(0))
        #expect(output.durationMilliseconds != nil)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/clang")))
    func reportsCompileErrorWithLine() async {
        let output = await run("int main(void) {\n  return y;\n}\n", file: "main.c")
        #expect(output.syntaxError?.line == 2)
        #expect(output.syntaxError?.message.contains("y") == true)
        #expect(output.stderr.contains("main.c:2"))
        #expect(!output.stderr.contains("BetterCoding-"))
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/clang")))
    func sandboxedCRuns() async {
        let output = await run("#include <stdio.h>\nint main(void) { puts(\"ok\"); return 3; }\n", file: "main.c", sandboxed: true)
        #expect(output.stdout == "ok\n")
        #expect(output.exit == .exited(3))
        #expect(output.failureSummary != nil)
    }

    @Test func runsJavaScript() async {
        let output = await run("const x = [1, 2, 3].map(n => n * 2);\nconsole.log(x.join(','));\n", file: "app.js")
        #expect(output.stdout.contains("2,4,6"))
        #expect(output.exit == .exited(0))
    }

    @Test func javaScriptExceptionHasLine() async {
        let output = await run("console.log('a');\nnope();\n", file: "app.js")
        #expect(output.stdout.contains("a"))
        #expect(output.exception?.line == 2)
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/ruby")))
    func runsRuby() async {
        let output = await run("puts [1, 2, 3].sum\n", file: "main.rb")
        #expect(output.stdout == "6\n")
    }

    @Test func shellRuns() async {
        let output = await run("echo bonjour\nexit 2\n", file: "script.sh")
        #expect(output.stdout == "bonjour\n")
        #expect(output.exit == .exited(2))
    }

    @Test func infiniteLoopTimesOut() async {
        let request = CodeRunRequest(
            code: "while true; do :; done\n", fileName: "loop.sh", language: .shell,
            sandboxed: false, timeout: .milliseconds(500), workingDirectory: FileManager.default.temporaryDirectory
        )
        var output = PythonRunOutput()
        for await event in runner.run(request) { output.apply(event) }
        #expect(output.exit == .timedOut)
    }
}
