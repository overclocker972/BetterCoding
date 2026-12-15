public import SwiftUI
import AppKit
public import SettingsStore

extension KeyCombo {
    /// Raccourci SwiftUI correspondant (nil pour « aucun »).
    public var keyboardShortcut: KeyboardShortcut? {
        guard !isNone else { return nil }
        let equivalent: KeyEquivalent
        switch key {
        case "return": equivalent = .return
        case "tab": equivalent = .tab
        case "space": equivalent = .space
        case "delete": equivalent = .delete
        case "forwardDelete": equivalent = .deleteForward
        case "escape": equivalent = .escape
        case "left": equivalent = .leftArrow
        case "right": equivalent = .rightArrow
        case "up": equivalent = .upArrow
        case "down": equivalent = .downArrow
        case "home": equivalent = .home
        case "end": equivalent = .end
        case "pageUp": equivalent = .pageUp
        case "pageDown": equivalent = .pageDown
        default:
            if isFunctionKey, let number = Int(key.dropFirst()),
               let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
                equivalent = KeyEquivalent(Character(scalar))
            } else if let character = key.first {
                equivalent = KeyEquivalent(character)
            } else {
                return nil
            }
        }
        var eventModifiers: EventModifiers = []
        if modifiers.contains(.command) { eventModifiers.insert(.command) }
        if modifiers.contains(.option) { eventModifiers.insert(.option) }
        if modifiers.contains(.shift) { eventModifiers.insert(.shift) }
        if modifiers.contains(.control) { eventModifiers.insert(.control) }
        return KeyboardShortcut(equivalent, modifiers: eventModifiers)
    }

    /// Combinaison d'un appui de touche (nil pour un modificateur seul).
    init?(event: NSEvent) {
        var set: Set<Modifier> = []
        let flags = event.modifierFlags
        if flags.contains(.command) { set.insert(.command) }
        if flags.contains(.option) { set.insert(.option) }
        if flags.contains(.shift) { set.insert(.shift) }
        if flags.contains(.control) { set.insert(.control) }
        guard let combo = KeyCombo.recorded(
            keyCode: event.keyCode,
            characters: event.characters(byApplyingModifiers: []),
            modifiers: set
        ) else { return nil }
        self = combo
    }
}

extension SettingsValues {
    /// Texte du raccourci d'une action, pour la palette et les bulles d'aide (nil : aucun).
    public func shortcutText(_ action: ShortcutAction) -> String? {
        shortcut(for: action)?.display
    }
}

extension View {
    /// Applique le raccourci choisi par l'utilisateur (aucun si retiré).
    func shortcut(_ action: ShortcutAction, in settings: SettingsValues) -> some View {
        keyboardShortcut(settings.shortcut(for: action)?.keyboardShortcut)
    }
}
