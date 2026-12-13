import AppKit
import SwiftUI
import DesignSystem
import Execution

/// Jeu pygame joué directement dans l'aperçu : affiche les images envoyées par le
/// programme et lui transmet le clavier et la souris (cliquer pour jouer).
struct GameView: View {
    let frame: GameFrame
    let isRunning: Bool
    let send: (InteractiveInput) -> Void
    @ViewState private var hasFocus = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            GameSurface(frame: frame, send: send, hasFocus: $hasFocus)
                .accessibilityLabel(Text(l: "preview.game.label"))
            if isRunning && !hasFocus {
                Label { Text(l: "preview.game.clickToPlay") } icon: { Image(systemName: "gamecontroller") }
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
            } else if !isRunning {
                Label { Text(l: "preview.game.ended") } icon: { Image(systemName: "stop.circle") }
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct GameSurface: NSViewRepresentable {
    let frame: GameFrame
    let send: (InteractiveInput) -> Void
    @Binding var hasFocus: Bool

    func makeNSView(context: Context) -> GameNSView {
        let view = GameNSView()
        update(view)
        return view
    }

    func updateNSView(_ view: GameNSView, context: Context) {
        update(view)
    }

    private func update(_ view: GameNSView) {
        view.frameImage = frame
        view.send = send
        view.focusChanged = { focused in
            if hasFocus != focused { hasFocus = focused }
        }
        view.needsDisplay = true
    }
}

/// Vue AppKit : dessin de l'image (proportions gardées) et capture des événements.
final class GameNSView: NSView {
    var frameImage: GameFrame?
    var send: (InteractiveInput) -> Void = { _ in }
    var focusChanged: (Bool) -> Void = { _ in }
    private var pressed: Set<String> = []

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        focusChanged(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        // Touches encore enfoncées : relâchées pour que le jeu ne reste pas bloqué.
        for key in pressed { send(.keyUp(key: key)) }
        pressed.removeAll()
        focusChanged(false)
        return true
    }

    /// Rectangle occupé par l'image dans la vue (proportions gardées, centré).
    var imageRect: CGRect {
        guard let frameImage else { return bounds }
        return Self.fit(width: frameImage.width, height: frameImage.height, in: bounds)
    }

    static func fit(width: Int, height: Int, in bounds: CGRect) -> CGRect {
        let scale = min(bounds.width / CGFloat(width), bounds.height / CGFloat(height))
        let size = CGSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale)
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let frameImage else { return }
        NSGraphicsContext.current?.imageInterpolation = .none
        frameImage.image.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Clavier

    override func keyDown(with event: NSEvent) {
        guard let key = Self.sdlName(for: event) else { return }
        pressed.insert(key)
        let text = event.isARepeat ? "" : (event.characters ?? "").filter { !$0.isASCII || $0.asciiValue! >= 32 }
        send(.keyDown(key: key, text: event.modifierFlags.contains(.command) ? "" : text, modifiers: Self.modifiers(event)))
    }

    override func keyUp(with event: NSEvent) {
        guard let key = Self.sdlName(for: event) else { return }
        pressed.remove(key)
        send(.keyUp(key: key, modifiers: Self.modifiers(event)))
    }

    override func flagsChanged(with event: NSEvent) {
        let names: [(NSEvent.ModifierFlags, UInt16, String)] = [
            (.shift, 56, "left shift"), (.shift, 60, "right shift"),
            (.control, 59, "left ctrl"), (.control, 62, "right ctrl"),
            (.option, 58, "left alt"), (.option, 61, "right alt"),
            (.command, 55, "left meta"), (.command, 54, "right meta"),
        ]
        guard let entry = names.first(where: { $0.1 == event.keyCode }) else { return }
        if event.modifierFlags.contains(entry.0) {
            pressed.insert(entry.2)
            send(.keyDown(key: entry.2, modifiers: Self.modifiers(event)))
        } else {
            pressed.remove(entry.2)
            send(.keyUp(key: entry.2, modifiers: Self.modifiers(event)))
        }
    }

    /// ⌘ + touche reste aux raccourcis de l'app (⌘R, ⌘S…).
    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }

    /// Nom de touche compris par `pygame.key.key_code`.
    static func sdlName(for event: NSEvent) -> String? {
        sdlName(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers)
    }

    static func sdlName(keyCode: UInt16, characters: String?) -> String? {
        switch keyCode {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        case 49: return "space"
        case 36, 76: return "return"
        case 53: return "escape"
        case 51: return "backspace"
        case 117: return "delete"
        case 48: return "tab"
        case 115: return "home"
        case 119: return "end"
        case 116: return "page up"
        case 121: return "page down"
        case 122: return "f1"
        case 120: return "f2"
        case 99: return "f3"
        case 118: return "f4"
        default: break
        }
        guard let character = characters?.lowercased().first, character.isASCII,
              let value = character.asciiValue, value >= 32, value < 127 else { return nil }
        return String(character)
    }

    static func modifiers(_ event: NSEvent) -> [String] {
        var result: [String] = []
        if event.modifierFlags.contains(.shift) { result.append("shift") }
        if event.modifierFlags.contains(.control) { result.append("ctrl") }
        if event.modifierFlags.contains(.option) { result.append("alt") }
        if event.modifierFlags.contains(.command) { result.append("meta") }
        return result
    }

    // MARK: Souris

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self
        ))
    }

    /// Point de la vue ramené aux pixels du jeu ; `nil` hors de l'image.
    func gamePoint(_ event: NSEvent) -> (x: Int, y: Int)? {
        guard let frameImage else { return nil }
        let location = convert(event.locationInWindow, from: nil)
        return Self.gamePoint(location, image: imageRect, width: frameImage.width, height: frameImage.height)
    }

    static func gamePoint(_ location: CGPoint, image: CGRect, width: Int, height: Int) -> (x: Int, y: Int)? {
        guard image.width > 0, image.height > 0, image.contains(location) else { return nil }
        let x = Int((location.x - image.minX) / image.width * CGFloat(width))
        let y = Int((location.y - image.minY) / image.height * CGFloat(height))
        return (min(max(x, 0), width - 1), min(max(y, 0), height - 1))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        mouse(event, button: 1, down: true)
    }
    override func mouseUp(with event: NSEvent) { mouse(event, button: 1, down: false) }
    override func rightMouseDown(with event: NSEvent) { mouse(event, button: 3, down: true) }
    override func rightMouseUp(with event: NSEvent) { mouse(event, button: 3, down: false) }
    override func otherMouseDown(with event: NSEvent) { mouse(event, button: 2, down: true) }
    override func otherMouseUp(with event: NSEvent) { mouse(event, button: 2, down: false) }
    override func mouseMoved(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }

    override func scrollWheel(with event: NSEvent) {
        let dx = Int(event.scrollingDeltaX.rounded()), dy = Int(event.scrollingDeltaY.rounded())
        guard dx != 0 || dy != 0 else { return }
        send(.wheel(dx: dx, dy: dy))
    }

    private func move(_ event: NSEvent) {
        guard let point = gamePoint(event) else { return }
        send(.mouseMove(x: point.x, y: point.y))
    }

    private func mouse(_ event: NSEvent, button: Int, down: Bool) {
        guard let point = gamePoint(event) else { return }
        send(down ? .mouseDown(x: point.x, y: point.y, button: button)
                  : .mouseUp(x: point.x, y: point.y, button: button))
    }
}
