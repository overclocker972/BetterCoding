import Foundation
import Testing
import Core
@testable import Execution

/// Résultat d'une cellule, rassemblé à partir de ses événements.
struct CellRun {
    var outputs: [NotebookOutput] = []
    var inputRequests: [String] = []
    var count: Int?
    var status: KernelCellStatus?

    var stdout: String {
        outputs.compactMap { if case .stream("stdout", let text) = $0.kind { text } else { nil } }.joined()
    }
    var stderr: String {
        outputs.compactMap { if case .stream("stderr", let text) = $0.kind { text } else { nil } }.joined()
    }
    var result: String? {
        outputs.lazy.compactMap { if case .executeResult = $0.kind { $0.text(for: "text/plain") } else { nil } }.first
    }
    var error: (name: String, value: String, traceback: [String])? {
        outputs.lazy.compactMap { if case .error(let n, let v, let t) = $0.kind { (n, v, t) } else { nil } }.first
    }
}

/// Tests de bout en bout : vrai processus `bc_kernel.py`.
@Suite("PythonKernel", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct PythonKernelTests {
    func makeKernel(sandboxed: Bool = true) -> PythonKernel {
        PythonKernel(
            interpreter: PythonLocator.defaultInterpreter()!,
            workingDirectory: FileManager.default.temporaryDirectory,
            sandboxed: sandboxed
        )
    }

    func run(_ kernel: PythonKernel, _ code: String, answer: String? = nil) async -> CellRun {
        var run = CellRun()
        for await event in kernel.execute(code) {
            switch event {
            case .output(let output): run.outputs.append(output)
            case .inputRequest(let prompt, _):
                run.inputRequests.append(prompt)
                if let answer { kernel.provideInput(answer) }
            case .finished(let count, let status):
                run.count = count
                run.status = status
            }
        }
        return run
    }

    @Test func variablesSurviveBetweenCells() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let first = await run(kernel, "x = 20\nprint('un')")
        #expect(first.status == .ok)
        #expect(first.count == 1)
        #expect(first.stdout == "un\n")
        let second = await run(kernel, "x + 22")
        #expect(second.status == .ok)
        #expect(second.count == 2)
        #expect(second.result == "42")
        #expect(kernel.pythonVersion != nil)
    }

    @Test func lastExpressionOnlyWhenNotNone() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let none = await run(kernel, "a = [1, 2]\na.append(3)")
        #expect(none.result == nil)
        let value = await run(kernel, "a")
        #expect(value.result == "[1, 2, 3]")
        let underscore = await run(kernel, "_")
        #expect(underscore.result == "[1, 2, 3]")
    }

    @Test func separatesStdoutAndStderr() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let cell = await run(kernel, "import sys\nprint('dehors')\nprint('attention', file=sys.stderr)")
        #expect(cell.stdout == "dehors\n")
        #expect(cell.stderr == "attention\n")
    }

    @Test func errorKeepsKernelAliveAndHidesKernelFrames() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let failed = await run(kernel, "def f():\n    return 1 / 0\nf()")
        #expect(failed.status == .error)
        let error = failed.error
        #expect(error?.name == "ZeroDivisionError")
        #expect(error?.traceback.joined().contains("bc_kernel") == false)
        #expect(error?.traceback.joined().contains("return 1 / 0") == true, "La ligne fautive est citée")
        let after = await run(kernel, "f.__name__")
        #expect(after.result == "'f'")
    }

    @Test func syntaxErrorIsReported() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let cell = await run(kernel, "def f(:\n  pass")
        #expect(cell.status == .error)
        #expect(cell.error?.name == "SyntaxError")
    }

    @Test func sysExitDoesNotKillKernel() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let cell = await run(kernel, "import sys\nsys.exit(3)")
        #expect(cell.status == .error)
        #expect(kernel.isAlive)
        let after = await run(kernel, "1 + 1")
        #expect(after.result == "2")
    }

    @Test func interruptStopsLongCellAndKeepsState() async throws {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        _ = await run(kernel, "gardé = 'oui'")
        let stream = kernel.execute("import time\nprint('début', flush=True)\nwhile True:\n    time.sleep(0.05)")
        let queued = kernel.execute("print('jamais')")
        var interruptSent = false
        var status: KernelCellStatus?
        for await event in stream {
            if case .output(let output) = event, case .stream(_, let text) = output.kind,
               text.contains("début"), !interruptSent {
                interruptSent = true
                kernel.interrupt()
            }
            if case .finished(_, let s) = event { status = s }
        }
        #expect(status == .interrupted)
        var queuedStatus: KernelCellStatus?
        for await event in queued { if case .finished(_, let s) = event { queuedStatus = s } }
        #expect(queuedStatus == .cancelled)
        let after = await run(kernel, "gardé")
        #expect(after.result == "'oui'")
    }

    @Test func stopOnErrorCancelsFollowingCells() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let failing = kernel.execute("raise ValueError('non')", stopOnError: true)
        let next = kernel.execute("print('ne doit pas tourner')")
        var statuses: [KernelCellStatus] = []
        for await event in failing { if case .finished(_, let s) = event { statuses.append(s) } }
        for await event in next { if case .finished(_, let s) = event { statuses.append(s) } }
        #expect(statuses == [.error, .cancelled])
    }

    @Test func inputIsAnsweredByTheApp() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let cell = await run(kernel, "nom = input('Ton nom ? ')\nprint('Salut', nom)", answer: "Léa")
        #expect(cell.inputRequests == ["Ton nom ? "])
        #expect(cell.stdout.contains("Salut Léa"))
        #expect(cell.status == .ok)
    }

    @Test func richDisplayUsesReprMethods() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let cell = await run(kernel, """
        class Gras:
            def _repr_html_(self): return '<b>gras</b>'
            def __repr__(self): return 'Gras()'
        display(Gras())
        Gras()
        """)
        let display = cell.outputs.first { if case .displayData = $0.kind { true } else { false } }
        #expect(display?.text(for: "text/html") == "<b>gras</b>")
        #expect(cell.result == "Gras()")
    }

    @Test func shutdownFinishesRunningCellAsDead() async {
        let kernel = makeKernel()
        let stream = kernel.execute("import time\nprint('go', flush=True)\ntime.sleep(30)")
        var status: KernelCellStatus?
        for await event in stream {
            if case .output = event { kernel.shutdown() }
            if case .finished(_, let s) = event { status = s }
        }
        #expect(status == .dead)
        #expect(!kernel.isAlive)
        let refused = await run(kernel, "1")
        #expect(refused.status == .dead)
    }

    @Test func restartGivesFreshNamespace() async {
        let first = makeKernel()
        _ = await run(first, "secret = 1")
        first.shutdown()
        let second = makeKernel()
        defer { second.shutdown() }
        let cell = await run(second, "'secret' in globals()")
        #expect(cell.result == "False")
        #expect(cell.count == 1)
    }

    @Test(.enabled(if: Self.hasMatplotlib, "matplotlib absent"))
    func matplotlibFigureBecomesPNG() async {
        let kernel = makeKernel()
        defer { kernel.shutdown() }
        let cell = await run(kernel, "import matplotlib.pyplot as plt\nplt.plot([1, 2, 3])\nplt.show()")
        #expect(cell.status == .ok, "\(cell.stderr) \(String(describing: cell.error))")
        let image = cell.outputs.lazy.compactMap { $0.imageData(for: "image/png") }.first
        #expect(image?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
    }

    static var hasMatplotlib: Bool {
        guard let python = PythonLocator.defaultInterpreter() else { return false }
        let process = Process()
        process.executableURL = python
        process.arguments = ["-c", "import matplotlib"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
