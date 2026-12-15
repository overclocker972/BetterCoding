import Foundation

/// Une combinaison de touches : une touche et des modificateurs.
/// La touche est un caractère en minuscule (« e », « 1 », « . », « ` ») ou un nom spécial
/// (`return`, `left`, `f6`…). Une touche vide veut dire « aucun raccourci ».
public struct KeyCombo: Codable, Hashable, Sendable {
    public enum Modifier: String, Codable, CaseIterable, Sendable, Comparable {
        case control, option, shift, command

        /// Ordre d'affichage de macOS : ⌃⌥⇧⌘.
        public static func < (lhs: Modifier, rhs: Modifier) -> Bool {
            allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
        }

        public var symbol: String {
            switch self {
            case .control: "⌃"
            case .option: "⌥"
            case .shift: "⇧"
            case .command: "⌘"
            }
        }
    }

    public var key: String
    public var modifiers: Set<Modifier>

    public init(_ key: String, _ modifiers: Set<Modifier> = []) {
        self.key = Self.specialSymbols[key] == nil && !Self.isFunctionKey(key) ? key.lowercased() : key
        self.modifiers = modifiers
    }

    /// « Aucun raccourci » (enregistré pour retirer un raccourci par défaut).
    public static let cleared = KeyCombo("", [])

    public var isNone: Bool { key.isEmpty }

    /// Noms spéciaux et leur symbole.
    public static let specialSymbols: [String: String] = [
        "return": "↩", "tab": "⇥", "space": "␣", "delete": "⌫", "forwardDelete": "⌦",
        "escape": "⎋", "left": "←", "right": "→", "up": "↑", "down": "↓",
        "home": "↖", "end": "↘", "pageUp": "⇞", "pageDown": "⇟",
    ]

    /// `f1` … `f20`.
    public static func isFunctionKey(_ key: String) -> Bool {
        guard key.hasPrefix("f"), let number = Int(key.dropFirst()) else { return false }
        return (1...20).contains(number)
    }

    public var isFunctionKey: Bool { Self.isFunctionKey(key) }

    /// Texte affiché, par exemple « ⇧⌘E », « ⌥⌘← » ou « F6 ».
    public var display: String {
        guard !isNone else { return "" }
        let keyText = Self.specialSymbols[key] ?? key.uppercased()
        return modifiers.sorted().map(\.symbol).joined() + keyText
    }

    /// Combinaisons laissées au système ou fixes dans l'app (copier, coller, réglages…).
    public static let reserved: Set<KeyCombo> = {
        var set: Set<KeyCombo> = []
        for key in ["q", "w", "h", "m", "c", "v", "x", "z", "a", "f", "g", ",", "n", "t"] {
            set.insert(KeyCombo(key, [.command]))
        }
        set.insert(KeyCombo("z", [.shift, .command]))
        set.insert(KeyCombo("g", [.shift, .command]))
        set.insert(KeyCombo("h", [.option, .command]))
        set.insert(KeyCombo("f", [.option, .command]))
        set.insert(KeyCombo("return", [.command]))
        for digit in 1...9 { set.insert(KeyCombo("\(digit)", [.control, .command])) }
        return set
    }()

    /// Pourquoi cette combinaison ne peut pas servir de raccourci (nil si elle convient).
    public enum Problem: Equatable, Sendable {
        /// Une simple lettre sans ⌘ ni ⌃ empêcherait de taper du texte.
        case needsModifier
        /// Combinaison réservée au système ou à l'app.
        case reserved
    }

    public var problem: Problem? {
        if isNone { return nil }
        if Self.reserved.contains(self) { return .reserved }
        if isFunctionKey { return nil }
        if modifiers.isDisjoint(with: [.command, .control]) { return .needsModifier }
        return nil
    }
}

/// Groupes de la page Réglages > Raccourcis.
public enum ShortcutGroup: String, CaseIterable, Sendable {
    case file, edit, view, run, debug

    public var titleKey: String { "shortcuts.group.\(rawValue)" }
}

/// Une action de menu dont le raccourci peut être changé.
public enum ShortcutAction: String, CaseIterable, Codable, Sendable {
    // Fichier
    case open, openFolder, save, closeTab, history, quickOpen, commandPalette
    case exportHTML, exportPDF, exportSnapshot
    // Édition
    case fold, unfold, foldAll, unfoldAll
    case nextOccurrence, allOccurrences, addCaretAbove, addCaretBelow
    case formatDocument, fixProblems
    // Présentation
    case toggleSidebar, toggleCode, togglePreview, toggleBottomPanel, toggleAI, focusMode, splitEditor
    // Exécution
    case liveMode, run, stop, packages, runAllTests, runFileTests
    // Débogage
    case debugStart, debugContinue, stepOver, stepInto, stepOut, debugStop

    public var group: ShortcutGroup {
        switch self {
        case .open, .openFolder, .save, .closeTab, .history, .quickOpen, .commandPalette,
             .exportHTML, .exportPDF, .exportSnapshot: .file
        case .fold, .unfold, .foldAll, .unfoldAll, .nextOccurrence, .allOccurrences,
             .addCaretAbove, .addCaretBelow, .formatDocument, .fixProblems: .edit
        case .toggleSidebar, .toggleCode, .togglePreview, .toggleBottomPanel, .toggleAI, .focusMode,
             .splitEditor: .view
        case .liveMode, .run, .stop, .packages, .runAllTests, .runFileTests: .run
        case .debugStart, .debugContinue, .stepOver, .stepInto, .stepOut, .debugStop: .debug
        }
    }

    /// Clé du titre (la même que celle du menu).
    public var titleKey: String {
        switch self {
        case .open: "menu.file.open"
        case .openFolder: "sidebar.openFolder"
        case .save: "menu.file.save"
        case .closeTab: "tab.close"
        case .history: "history.open"
        case .quickOpen: "palette.quickOpen"
        case .commandPalette: "palette.commands"
        case .exportHTML: "palette.export.html"
        case .exportPDF: "palette.export.pdf"
        case .exportSnapshot: "palette.export.snapshot"
        case .fold: "menu.fold.fold"
        case .unfold: "menu.fold.unfold"
        case .foldAll: "menu.fold.foldAll"
        case .unfoldAll: "menu.fold.unfoldAll"
        case .nextOccurrence: "menu.cursors.nextOccurrence"
        case .allOccurrences: "menu.cursors.allOccurrences"
        case .addCaretAbove: "menu.cursors.addAbove"
        case .addCaretBelow: "menu.cursors.addBelow"
        case .formatDocument: "editor.formatDocument"
        case .fixProblems: "editor.fixProblems"
        case .toggleSidebar: "toolbar.sidebar"
        case .toggleCode: "center.code"
        case .togglePreview: "toolbar.preview"
        case .toggleBottomPanel: "toolbar.bottom"
        case .toggleAI: "toolbar.ai"
        case .focusMode: "focus.mode"
        case .splitEditor: "editor.split"
        case .liveMode: "menu.run.live"
        case .run: "run.run"
        case .stop: "run.stop"
        case .packages: "packages.open"
        case .runAllTests: "tests.runAll"
        case .runFileTests: "tests.runFile"
        case .debugStart: "debug.start"
        case .debugContinue: "debug.continue"
        case .stepOver: "debug.stepOver"
        case .stepInto: "debug.stepInto"
        case .stepOut: "debug.stepOut"
        case .debugStop: "debug.stop"
        }
    }

    /// Raccourci d'origine (nil : aucun).
    public var defaultCombo: KeyCombo? {
        switch self {
        case .open: KeyCombo("o", [.command])
        case .openFolder: KeyCombo("o", [.shift, .command])
        case .save: KeyCombo("s", [.command])
        case .closeTab: KeyCombo("w", [.option, .command])
        case .history: KeyCombo("h", [.control, .command])
        case .quickOpen: KeyCombo("p", [.command])
        case .commandPalette: KeyCombo("p", [.shift, .command])
        case .exportHTML: nil
        case .exportPDF: KeyCombo("e", [.shift, .command])
        case .exportSnapshot: KeyCombo("e", [.option, .shift, .command])
        case .fold: KeyCombo("left", [.option, .command])
        case .unfold: KeyCombo("right", [.option, .command])
        case .foldAll: KeyCombo("left", [.option, .shift, .command])
        case .unfoldAll: KeyCombo("right", [.option, .shift, .command])
        case .nextOccurrence: KeyCombo("d", [.command])
        case .allOccurrences: KeyCombo("l", [.shift, .command])
        case .addCaretAbove: KeyCombo("up", [.option, .command])
        case .addCaretBelow: KeyCombo("down", [.option, .command])
        case .formatDocument: KeyCombo("f", [.option, .shift])
        case .fixProblems: nil
        case .toggleSidebar: KeyCombo("s", [.control, .command])
        case .toggleCode: nil
        case .togglePreview: KeyCombo("p", [.option, .command])
        case .toggleBottomPanel: KeyCombo("`", [.control])
        case .toggleAI: KeyCombo("i", [.control, .command])
        case .focusMode: KeyCombo("return", [.control, .command])
        case .splitEditor: KeyCombo("\\", [.command])
        case .liveMode: KeyCombo("l", [.control, .command])
        case .run: KeyCombo("r", [.command])
        case .stop: KeyCombo(".", [.command])
        case .packages: nil
        case .runAllTests: KeyCombo("u", [.command])
        case .runFileTests: KeyCombo("u", [.shift, .command])
        case .debugStart: KeyCombo("d", [.shift, .command])
        case .debugContinue: KeyCombo("y", [.control, .command])
        case .stepOver: KeyCombo("f6")
        case .stepInto: KeyCombo("f7")
        case .stepOut: KeyCombo("f8")
        case .debugStop: KeyCombo(".", [.shift, .command])
        }
    }
}

extension SettingsValues {
    /// Raccourci en vigueur pour une action (nil : aucun).
    public func shortcut(for action: ShortcutAction) -> KeyCombo? {
        if let custom = customShortcuts[action.rawValue] { return custom.isNone ? nil : custom }
        return action.defaultCombo
    }

    /// Vrai si l'utilisateur a changé le raccourci de cette action.
    public func isCustomized(_ action: ShortcutAction) -> Bool {
        customShortcuts[action.rawValue] != nil
    }

    /// Change le raccourci d'une action (nil : aucun). Une autre action qui utilisait
    /// déjà cette combinaison la perd ; ces actions sont renvoyées.
    @discardableResult
    public mutating func setShortcut(_ combo: KeyCombo?, for action: ShortcutAction) -> [ShortcutAction] {
        let wanted = combo.flatMap { $0.isNone ? nil : $0 }
        var displaced: [ShortcutAction] = []
        if let wanted {
            for other in ShortcutAction.allCases where other != action && shortcut(for: other) == wanted {
                store(nil, for: other)
                displaced.append(other)
            }
        }
        store(wanted, for: action)
        return displaced
    }

    /// Remet le raccourci d'origine d'une action ; libère la combinaison chez une autre action.
    @discardableResult
    public mutating func resetShortcut(_ action: ShortcutAction) -> [ShortcutAction] {
        setShortcut(action.defaultCombo, for: action)
    }

    /// Remet tous les raccourcis d'origine.
    public mutating func resetAllShortcuts() {
        customShortcuts = [:]
    }

    private mutating func store(_ combo: KeyCombo?, for action: ShortcutAction) {
        if combo == action.defaultCombo {
            customShortcuts[action.rawValue] = nil
        } else {
            customShortcuts[action.rawValue] = combo ?? KeyCombo.cleared
        }
    }
}

extension KeyCombo {
    /// Codes matériels des touches qui n'ont pas de caractère imprimable.
    static let specialKeyCodes: [UInt16: String] = [
        36: "return", 76: "return", 48: "tab", 49: "space", 51: "delete", 117: "forwardDelete",
        53: "escape", 123: "left", 124: "right", 125: "down", 126: "up",
        115: "home", 119: "end", 116: "pageUp", 121: "pageDown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8",
        101: "f9", 109: "f10", 103: "f11", 111: "f12", 105: "f13", 107: "f14", 113: "f15",
        106: "f16", 64: "f17", 79: "f18", 80: "f19", 90: "f20",
    ]

    /// Combinaison tapée au clavier, à partir du code de la touche et du caractère produit
    /// sans modificateur. Nil pour une touche seule de modificateur (⇧, ⌘…).
    public static func recorded(keyCode: UInt16, characters: String?, modifiers: Set<Modifier>) -> KeyCombo? {
        if let name = specialKeyCodes[keyCode] { return KeyCombo(name, modifiers) }
        guard let character = characters?.first, !character.isWhitespace,
              !(character.unicodeScalars.first.map { CharacterSet.controlCharacters.contains($0) } ?? true)
        else { return nil }
        return KeyCombo(String(character), modifiers)
    }
}
