import Foundation
import Testing
@testable import Execution

/// pygame est-il installé dans l'interpréteur utilisé par les tests ?
private let pygameAvailable: Bool = {
    guard let python = PythonLocator.defaultInterpreter() else { return false }
    let process = Process()
    process.executableURL = python
    process.arguments = ["-c", "import pygame"]
    process.environment = ["PYGAME_HIDE_SUPPORT_PROMPT": "1", "SDL_VIDEODRIVER": "dummy"]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}()

@Suite("Messages des jeux")
struct GameMessageTests {
    @Test func decodesFrameMessage() throws {
        let json = #"{"type":"frame","format":"jpeg","data":"AAEC","width":320,"height":240}"#
        let message = try JSONDecoder().decode(RuntimeMessage.self, from: Data(json.utf8))
        #expect(message == .frame(LiveFrame(format: "jpeg", data: "AAEC", width: 320, height: 240)))
    }

    @Test func encodesKeyboardAndMouseInput() {
        let key = InteractiveInput.keyDown(key: "right", text: "", modifiers: ["shift"]).json
        #expect(key["type"] as? String == "keydown")
        #expect(key["key"] as? String == "right")
        #expect(key["mods"] as? [String] == ["shift"])
        let click = InteractiveInput.mouseDown(x: 5, y: 6, button: 1).json
        #expect(click["type"] as? String == "mousedown")
        #expect(click["x"] as? Int == 5)
        #expect(click["button"] as? Int == 1)
    }
}

/// Vrai programme pygame : images envoyées à l'app, touches reçues sur stdin.
@Suite("Jeux pygame", .enabled(if: pygameAvailable, "pygame non installé"))
struct InteractiveGameTests {
    let runner = PythonRunner(interpreter: PythonLocator.defaultInterpreter()!)

    let game = """
    import pygame
    pygame.init()
    screen = pygame.display.set_mode((160, 120))
    clock = pygame.time.Clock()
    x = 10
    running = True
    while running:
        for event in pygame.event.get():
            if event.type == pygame.QUIT:
                running = False
            elif event.type == pygame.KEYDOWN and event.key == pygame.K_RIGHT:
                x += 50
                print("right", x, flush=True)
        screen.fill((0, 0, 40))
        pygame.draw.rect(screen, (255, 200, 0), (x, 50, 20, 20))
        pygame.display.flip()
        clock.tick(60)
    print("bye")
    """

    func play(safeMode: Bool) async -> (frames: [LiveFrame], output: PythonRunOutput) {
        let request = PythonRunRequest(
            code: game, safeMode: safeMode, timeout: .seconds(20),
            workingDirectory: FileManager.default.temporaryDirectory, inlineValues: false
        )
        let session = runner.interactive(request)
        var frames: [LiveFrame] = []
        var output = PythonRunOutput()
        var sentKey = false
        var sentQuit = false
        for await event in session.events {
            output.apply(event)
            if case .message(.frame(let frame)) = event {
                frames.append(frame)
                if !sentKey {
                    sentKey = true
                    session.send(.keyDown(key: "right"))
                    session.send(.keyUp(key: "right"))
                }
            }
            if case .stdout = event, output.stdout.contains("right 60"), !sentQuit {
                sentQuit = true
                session.send(.quit)
            }
        }
        return (frames, output)
    }

    @Test func sendsFramesAndReactsToKeys() async {
        let result = await play(safeMode: false)
        #expect(!result.frames.isEmpty)
        #expect(result.frames.first?.width == 160)
        #expect(result.frames.first?.height == 120)
        #expect(result.frames.first.flatMap { Data(base64Encoded: $0.data) }?.prefix(2) == Data([0xFF, 0xD8]))
        #expect(result.output.stdout.contains("right 60"))
        #expect(result.output.stdout.contains("bye"))
        #expect(result.output.exit == .exited(0))
    }

    @Test func runsInSafeMode() async {
        let result = await play(safeMode: true)
        #expect(!result.frames.isEmpty)
        #expect(result.output.stdout.contains("right 60"))
        #expect(result.output.exit == .exited(0))
    }
}

/// tkinter est-il installé dans l'interpréteur utilisé par les tests ?
private let tkinterAvailable: Bool = {
    guard let python = PythonLocator.defaultInterpreter() else { return false }
    let process = Process()
    process.executableURL = python
    process.arguments = ["-c", "import tkinter"]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}()

@Suite("Messages des fenêtres tkinter")
struct NativeWindowMessageTests {
    @Test func encodesPlacementAndVisibility() {
        let place = InteractiveInput.place(x: 10, y: 20, width: 300, height: 200).json
        #expect(place["type"] as? String == "place")
        #expect(place["x"] as? Double == 10)
        #expect(place["y"] as? Double == 20)
        #expect(place["w"] as? Double == 300)
        #expect(place["h"] as? Double == 200)
        let visible = InteractiveInput.visibility(true).json
        #expect(visible["type"] as? String == "visibility")
        #expect(visible["visible"] as? Bool == true)
    }
}

/// Vraie fenêtre tkinter : elle reste invisible tant que l'app n'a pas donné sa place,
/// et se ferme proprement quand l'app le demande.
@Suite("Fenêtres tkinter", .enabled(if: tkinterAvailable, "tkinter non installé"))
struct InteractiveTkinterTests {
    let runner = PythonRunner(interpreter: PythonLocator.defaultInterpreter()!)

    func open(safeMode: Bool) async -> (pid: pid_t?, output: PythonRunOutput) {
        let code = """
        import tkinter
        root = tkinter.Tk()
        root.geometry("200x100")
        tkinter.Label(root, text="hi").pack()
        root.after(300, lambda: print("ready", root.winfo_width() > 0, flush=True))
        root.mainloop()
        print("closed")
        """
        let request = PythonRunRequest(
            code: code, safeMode: safeMode, timeout: .seconds(20),
            workingDirectory: FileManager.default.temporaryDirectory, inlineValues: false
        )
        let session = runner.interactive(request, kind: .tkinter)
        var output = PythonRunOutput()
        var pid: pid_t?
        var sentQuit = false
        for await event in session.events {
            output.apply(event)
            if pid == nil { pid = session.processID }
            if case .stdout = event, output.stdout.contains("ready"), !sentQuit {
                sentQuit = true
                session.send(.visibility(false))
                session.send(.quit)
            }
        }
        return (pid, output)
    }

    @Test func opensAndClosesWindow() async {
        let result = await open(safeMode: false)
        #expect(result.pid != nil)
        #expect(result.output.stdout.contains("ready True"))
        #expect(result.output.stdout.contains("closed"))
        #expect(result.output.exit == .exited(0))
    }

    @Test func runsInSafeMode() async {
        let result = await open(safeMode: true)
        #expect(result.output.stdout.contains("ready True"))
        #expect(result.output.exit == .exited(0))
    }
}

@Suite("Types de fenêtres")
struct InteractiveKindTests {
    @Test func qtUsesNativeWindow() {
        #expect(InteractiveKind.qt.usesNativeWindow)
        #expect(InteractiveKind.tkinter.usesNativeWindow)
        #expect(!InteractiveKind.pygame.usesNativeWindow)
        #expect(InteractiveKind.qt.rawValue == "qt")
    }
}

/// Dossier facultatif où PySide6 est installé (variable BC_QT_SITE), sinon l'interpréteur seul.
private let qtExtraPaths: [URL] = {
    guard let site = ProcessInfo.processInfo.environment["BC_QT_SITE"], !site.isEmpty else { return [] }
    return [URL(fileURLWithPath: site)]
}()

/// PySide6 est-il installé ? Qt n'est pas fourni avec l'app : l'utilisateur l'installe avec pip.
private let qtAvailable: Bool = {
    guard let python = PythonLocator.defaultInterpreter() else { return false }
    let process = Process()
    process.executableURL = python
    process.arguments = ["-c", "import PySide6.QtWidgets"]
    var environment = ProcessInfo.processInfo.environment
    if let site = qtExtraPaths.first { environment["PYTHONPATH"] = site.path }
    process.environment = environment
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}()

/// Vraie fenêtre Qt : elle s'ouvre, puis se ferme quand l'app le demande.
@Suite("Fenêtres Qt", .enabled(if: qtAvailable, "PySide6 non installé"))
struct InteractiveQtTests {
    let runner = PythonRunner(interpreter: PythonLocator.defaultInterpreter()!)

    @Test func opensAndClosesWindow() async {
        let code = """
        from PySide6.QtWidgets import QApplication, QWidget
        from PySide6.QtCore import QTimer
        app = QApplication([])
        w = QWidget()
        w.resize(200, 100)
        w.show()
        QTimer.singleShot(300, lambda: print("ready", w.isVisible(), flush=True))
        app.exec()
        print("closed")
        """
        let request = PythonRunRequest(
            code: code, safeMode: false, timeout: .seconds(30),
            workingDirectory: FileManager.default.temporaryDirectory, inlineValues: false,
            extraPaths: qtExtraPaths
        )
        let session = runner.interactive(request, kind: .qt)
        var output = PythonRunOutput()
        var sentQuit = false
        for await event in session.events {
            output.apply(event)
            if case .stdout = event, output.stdout.contains("ready"), !sentQuit {
                sentQuit = true
                session.send(.place(x: 100, y: 100, width: 300, height: 200))
                session.send(.visibility(false))
                session.send(.quit)
            }
        }
        #expect(output.stdout.contains("ready"))
        #expect(output.stdout.contains("closed"))
        #expect(output.exit == .exited(0))
    }
}
