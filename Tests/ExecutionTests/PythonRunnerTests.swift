import Foundation
import Testing
@testable import Execution

/// Tests de bout en bout : vrai processus Python, vrai runtime.
@Suite("PythonRunner", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct PythonRunnerTests {
    let runner = PythonRunner(interpreter: PythonLocator.defaultInterpreter()!)
    let workDir = FileManager.default.temporaryDirectory

    func run(_ code: String, safeMode: Bool = true, timeout: Duration = .seconds(5)) async -> PythonRunOutput {
        var output = PythonRunOutput()
        let request = PythonRunRequest(code: code, safeMode: safeMode, timeout: timeout, workingDirectory: workDir)
        for await event in runner.run(request) { output.apply(event) }
        return output
    }

    @Test func printsToStdoutAndReportsVariables() async {
        let output = await run("x = 21 * 2\nprint('bonjour', x)")
        #expect(output.stdout == "bonjour 42\n")
        #expect(output.exit == .exited(0))
        #expect(output.variables.contains { $0.name == "x" && $0.repr == "42" })
        #expect(output.durationMilliseconds != nil)
    }

    @Test func reportsSyntaxErrorWithLine() async {
        let output = await run("a = 1\ndef f(:\n  pass")
        #expect(output.isSyntaxInvalid)
        #expect(output.syntaxError?.line == 2)
    }

    @Test func reportsExceptionWithUserLine() async {
        let output = await run("a = 1\nb = 0\nprint(a / b)")
        #expect(output.exception?.name == "ZeroDivisionError")
        #expect(output.exception?.line == 3)
        #expect(output.exception?.traceback.contains("runner.py") == false, "Les cadres du runner sont masqués")
    }

    @Test func infiniteLoopIsKilledByTimeout() async {
        let clock = ContinuousClock()
        let start = clock.now
        let output = await run("while True:\n    pass", timeout: .milliseconds(600))
        #expect(output.exit == .timedOut)
        #expect(clock.now - start < .seconds(4))
    }

    @Test func safeModeBlocksFileWritesNetworkAndSubprocesses() async {
        let target = FileManager.default.temporaryDirectory.appending(path: "bc-test-\(UUID()).txt")
        let write = await run("open(\(String(reflecting: target.path)), 'w').write('x')")
        #expect(write.blockedActions == ["écriture de fichier"])
        #expect(!FileManager.default.fileExists(atPath: target.path))

        let network = await run("import socket\nsocket.create_connection(('127.0.0.1', 9))")
        #expect(network.blockedActions == ["accès réseau"])

        let subprocess = await run("import subprocess\nsubprocess.run(['echo', 'x'])")
        #expect(subprocess.blockedActions == ["lancement d'un programme"])

        let remove = await run("import os\nos.remove('/tmp/nexiste-pas')")
        #expect(remove.blockedActions == ["suppression de fichier"])
    }

    /// ctypes contourne les crochets d'audit Python : seul le noyau (sandbox-exec) arrête l'écriture.
    @Test func systemSandboxBlocksWritesThatBypassPython() async {
        let target = FileManager.default.temporaryDirectory.appending(path: "bc-test-\(UUID()).txt")
        let code = """
        import ctypes, os
        libc = ctypes.CDLL(None, use_errno=True)
        fd = libc.open(\(String(reflecting: target.path)).encode(), os.O_WRONLY | os.O_CREAT, 0o644)
        print("fd", fd, "errno", ctypes.get_errno())
        """
        let sandboxed = await run(code)
        #expect(sandboxed.stdout.hasPrefix("fd -1 errno 1"))
        #expect(!FileManager.default.fileExists(atPath: target.path))

        let manual = await run(code, safeMode: false)
        #expect(!manual.stdout.hasPrefix("fd -1"))
        #expect(FileManager.default.fileExists(atPath: target.path))
        try? FileManager.default.removeItem(at: target)
    }

    @Test func safeModeStillAllowsReadingAndTempFiles() async {
        let output = await run("""
        import tempfile, os
        with tempfile.NamedTemporaryFile('w', delete=False) as f:
            f.write('ok')
        print(open(f.name).read())
        os.remove(f.name)
        """)
        #expect(output.blockedActions.isEmpty)
        #expect(output.stdout == "ok\n")
    }

    @Test func manualRunWithoutSafeModeCanWrite() async {
        let target = FileManager.default.temporaryDirectory.appending(path: "bc-test-\(UUID()).txt")
        defer { try? FileManager.default.removeItem(at: target) }
        let output = await run("open(\(String(reflecting: target.path)), 'w').write('x')", safeMode: false)
        #expect(output.blockedActions.isEmpty)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func turtleDrawingProducesSVGWithLineNumbers() async {
        let output = await run("""
        import turtle
        t = turtle.Turtle()
        t.forward(100)
        t.left(90)
        t.forward(50)
        turtle.done()
        """)
        let svg = try? #require(output.turtleSVG)
        #expect(svg?.hasPrefix("<svg") == true)
        #expect(svg?.contains("data-bc-line=\"3\"") == true)
        #expect(output.exception == nil)
    }

    /// Ne tourne que si matplotlib est installé (Python embarqué : BC_PYTHON=Vendor/python/bin/python3).
    @Test func matplotlibFigureIsCapturedInSafeMode() async {
        let probe = await run("import matplotlib")
        guard probe.exception == nil else { return }
        // Le premier import peut construire le cache des polices : délai large.
        let output = await run("""
        import numpy as np
        import matplotlib.pyplot as plt
        x = np.linspace(0, 6.28, 50)
        plt.plot(x, np.sin(x))
        plt.show()
        """, timeout: .seconds(60))
        #expect(output.exception == nil)
        #expect(output.blockedActions.isEmpty)
        #expect(output.images.count == 1)
        #expect(output.images.first?.data.isEmpty == false)
    }

    /// Ne tourne que si plotly est installé (Python embarqué).
    @Test func plotlyFigureIsSentToThePreview() async {
        let probe = await run("import plotly")
        guard probe.exception == nil else { return }
        let output = await run("""
        import plotly.graph_objects as go
        fig = go.Figure(go.Bar(x=["a", "b"], y=[1, 3]))
        fig.show()
        """, timeout: .seconds(60))
        #expect(output.exception == nil)
        #expect(output.blockedActions.isEmpty)
        #expect(output.images.count == 1)
        #expect(output.images.first?.format == "plotly")
        #expect(output.images.first?.data.contains("\"bar\"") == true)
        #expect(output.images.first.map { FileManager.default.fileExists(atPath: $0.source) } == true)
    }

    @Test func inlineValuesShowLastValueAndHitCount() async {
        let code = """
        x = 42
        total = 0
        for i in range(5):
            total += i
        x * 2
        nums = [
            1, 2,
        ]
        def f(a):
            b = a + 1
            return b
        f(1)
        print("ok")
        """
        let output = await run(code)
        let byLine = Dictionary(uniqueKeysWithValues: output.inlineValues.map { ($0.line, $0) })
        #expect(byLine[1]?.text == "x = 42")
        #expect(byLine[3]?.text == "i = 4")
        #expect(byLine[3]?.hits == 5)
        #expect(byLine[4]?.text == "total = 10")
        #expect(byLine[4]?.hits == 5)
        #expect(byLine[5]?.text == "84")
        #expect(byLine[8]?.text == "nums = [1, 2]", "Affectation sur plusieurs lignes : valeur sur la dernière")
        #expect(byLine[10]?.text == "b = 2")
        #expect(byLine[12]?.text == "2")
        #expect(byLine[13] == nil, "print renvoie None : rien à afficher")
        #expect(output.inlineValuesTruncated == false)
        #expect(output.stdout == "ok\n")
    }

    @Test func inlineValuesCanBeDisabledAndSurviveExceptions() async {
        var output = PythonRunOutput()
        let request = PythonRunRequest(code: "x = 1", workingDirectory: workDir, inlineValues: false)
        for await event in runner.run(request) { output.apply(event) }
        #expect(output.inlineValues.isEmpty)

        let failing = await run("y = 5\nraise ValueError('non')")
        #expect(failing.exception?.name == "ValueError")
        #expect(failing.inlineValues == [InlineValue(line: 1, text: "y = 5", hits: 1)])
    }

    @Test func inlineValuesStopOnHugeLoops() async {
        let output = await run("n = 0\nfor i in range(1_000_000):\n    n += 1")
        #expect(output.exit == .exited(0))
        #expect(output.inlineValuesTruncated)
        #expect(output.variables.contains { $0.name == "n" && $0.repr == "1000000" }, "Le code continue sans traçage")
    }

    @Test func excessiveOutputIsStopped() async {
        var limited = runner
        limited.maxOutputBytes = 50_000
        var output = PythonRunOutput()
        for await event in limited.run(PythonRunRequest(code: "while True: print('x' * 1000)", workingDirectory: workDir)) {
            output.apply(event)
        }
        #expect(output.exit == .outputLimitExceeded)
    }

    @Test func cancellingTheConsumerKillsTheProcess() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "bc-cancel-\(UUID()).txt")
        defer { try? FileManager.default.removeItem(at: marker) }
        let code = "import time\ntime.sleep(1.5)\nopen(\(String(reflecting: marker.path)), 'w').write('x')"
        let task = Task {
            for await _ in runner.run(PythonRunRequest(code: code, safeMode: false, workingDirectory: workDir)) {}
        }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        try await Task.sleep(for: .seconds(2))
        #expect(!FileManager.default.fileExists(atPath: marker.path), "Le processus a été tué avant d'écrire")
    }
}

@Suite("UTF8ChunkDecoder")
struct UTF8ChunkDecoderTests {
    @Test func reassemblesSplitCharacters() {
        var decoder = UTF8ChunkDecoder()
        let bytes = Array("é🙂".utf8)
        var text = ""
        for byte in bytes { text += decoder.decode([byte]) }
        #expect(text == "é🙂")
    }
}

/// Réserve de processus chauds : même comportement qu'à froid, démarrage préparé.
@Suite("Processus chauds", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct WarmPoolTests {
    let pool = WarmPool()
    var runner: PythonRunner { PythonRunner(interpreter: PythonLocator.defaultInterpreter()!, warmPool: pool) }
    let workDir = URL(filePath: FileManager.default.temporaryDirectory.path).resolvingSymlinksInPath()

    func run(_ code: String, safeMode: Bool = true, timeout: Duration = .seconds(5)) async -> PythonRunOutput {
        var output = PythonRunOutput()
        let request = PythonRunRequest(code: code, safeMode: safeMode, timeout: timeout, workingDirectory: workDir)
        for await event in runner.run(request) { output.apply(event) }
        return output
    }

    /// Attend qu'un processus chaud soit prêt dans la réserve.
    func waitForWarm() async throws {
        for _ in 0..<100 where pool.count == 0 {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(pool.count == 1)
    }

    /// Code qui dit s'il tourne dans un processus chaud (BC_OPTIONS n'y est pas défini).
    static let probe = """
        import os, sys
        warm = os.environ.get('BC_OPTIONS') is None
        print('chaud' if warm else 'froid', os.path.realpath(os.getcwd()))
        try:
            input()
        except EOFError:
            print('stdin fermé')
        """

    @Test func successiveRunsUseWarmProcesses() async throws {
        runner.prewarm(safeMode: true)
        try await waitForWarm()
        let first = await run(Self.probe)
        // realpath donne /private/var/… alors que Foundation garde /var/… : on compare la fin.
        #expect(first.stdout.hasPrefix("chaud /"))
        #expect(first.stdout.hasSuffix("/\(workDir.lastPathComponent)\nstdin fermé\n"))
        #expect(first.exit == .exited(0))
        #expect(first.variables.contains { $0.name == "warm" && $0.repr == "True" })

        // L'exécution a relancé un processus chaud pour la suivante.
        try await waitForWarm()
        let second = await run("import sys\nx = 1\nprint('matplotlib.pyplot' in sys.modules)")
        #expect(second.stdout == "True\n", "numpy et matplotlib déjà chargés")
        #expect(second.inlineValues.contains { $0.line == 2 && $0.text == "x = 1" })
    }

    @Test func firstRunWithoutWarmProcessIsColdThenPoolFills() async throws {
        let output = await run(Self.probe)
        #expect(output.stdout.hasPrefix("froid "))
        try await waitForWarm()
    }

    @Test func warmProcessKeepsSafeModeAndTimeout() async throws {
        runner.prewarm(safeMode: true)
        try await waitForWarm()
        let target = FileManager.default.temporaryDirectory.appending(path: "bc-test-\(UUID()).txt")
        let write = await run("open(\(String(reflecting: target.path)), 'w').write('x')")
        #expect(write.blockedActions == ["écriture de fichier"])
        #expect(!FileManager.default.fileExists(atPath: target.path))

        try await waitForWarm()
        let loop = await run("while True:\n    pass", timeout: .milliseconds(600))
        #expect(loop.exit == .timedOut)
    }

    @Test func manualAndLiveRunsHaveSeparateWarmProcesses() async throws {
        runner.prewarm(safeMode: true)
        try await waitForWarm()
        // Mode sûr désactivé (⌘R) : ne prend pas le processus du mode sûr.
        let manual = await run(Self.probe, safeMode: false)
        #expect(manual.stdout.hasPrefix("froid "))
        for _ in 0..<100 where pool.count < 2 {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(pool.count == 2)
    }
}

