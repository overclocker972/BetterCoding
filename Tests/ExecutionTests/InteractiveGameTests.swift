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
