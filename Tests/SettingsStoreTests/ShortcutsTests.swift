import Foundation
import Testing
import SettingsStore

@Suite("Raccourcis personnalisables")
struct ShortcutsTests {
    @Test func displaysLikeMacOSMenus() {
        #expect(KeyCombo("E", [.command, .shift]).display == "⇧⌘E")
        #expect(KeyCombo("left", [.command, .option, .shift]).display == "⌥⇧⌘←")
        #expect(KeyCombo("return", [.command, .control]).display == "⌃⌘↩")
        #expect(KeyCombo("f6").display == "F6")
        #expect(KeyCombo.cleared.display == "")
    }

    @Test func everyDefaultIsUniqueAndAcceptable() {
        let defaults = ShortcutAction.allCases.compactMap(\.defaultCombo)
        #expect(Set(defaults).count == defaults.count, "Deux actions ont le même raccourci d'origine")
        for combo in defaults where !combo.isFunctionKey {
            // ⇧⌥F (formater) et ⌃` restent permis : ils sont d'origine.
            if combo.problem == .needsModifier { #expect(combo.modifiers.contains(.option) || combo.modifiers.contains(.control)) }
            #expect(combo.problem != .reserved, "\(combo.display) est réservé")
        }
    }

    @Test func rejectsPlainLettersAndReservedCombos() {
        #expect(KeyCombo("k", [.shift]).problem == .needsModifier)
        #expect(KeyCombo("c", [.command]).problem == .reserved)
        #expect(KeyCombo("3", [.control, .command]).problem == .reserved)
        #expect(KeyCombo("k", [.command]).problem == nil)
        #expect(KeyCombo("f5").problem == nil)
    }

    @Test func customShortcutReplacesDefault() {
        var values = SettingsValues()
        #expect(values.shortcut(for: .run) == KeyCombo("r", [.command]))
        values.setShortcut(KeyCombo("k", [.command, .option]), for: .run)
        #expect(values.shortcut(for: .run) == KeyCombo("k", [.command, .option]))
        #expect(values.isCustomized(.run))
        values.resetShortcut(.run)
        #expect(!values.isCustomized(.run))
        #expect(values.customShortcuts.isEmpty)
    }

    @Test func removingAShortcutIsRemembered() {
        var values = SettingsValues()
        values.setShortcut(nil, for: .save)
        #expect(values.shortcut(for: .save) == nil)
        #expect(values.isCustomized(.save))
        values.setShortcut(nil, for: .packages)
        #expect(!values.isCustomized(.packages), "Pas de raccourci d'origine : rien à retenir")
    }

    @Test func conflictTakesTheComboFromTheOtherAction() {
        var values = SettingsValues()
        let displaced = values.setShortcut(KeyCombo("s", [.command]), for: .run)
        #expect(displaced == [.save])
        #expect(values.shortcut(for: .save) == nil)
        #expect(values.shortcut(for: .run) == KeyCombo("s", [.command]))
        // Rétablir ⌘S pour « Enregistrer » le reprend à « Exécuter ».
        #expect(values.resetShortcut(.save) == [.run])
        #expect(values.shortcut(for: .run) == nil)
        values.resetAllShortcuts()
        #expect(values.shortcut(for: .run) == KeyCombo("r", [.command]))
    }

    @Test func survivesJSONAndDropsUnknownActions() throws {
        var values = SettingsValues()
        values.setShortcut(KeyCombo("j", [.command, .control]), for: .toggleAI)
        values.setShortcut(nil, for: .stepOver)
        values.customShortcuts["ancienneAction"] = KeyCombo("x", [.command, .control])
        let data = try JSONEncoder().encode(values)
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: data).normalized()
        #expect(decoded.shortcut(for: .toggleAI) == KeyCombo("j", [.command, .control]))
        #expect(decoded.shortcut(for: .stepOver) == nil)
        #expect(decoded.customShortcuts["ancienneAction"] == nil)
    }

    @Test func oldSettingsWithoutShortcutsStillLoad() throws {
        let json = #"{"glassEnabled": false}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SettingsValues.self, from: json)
        #expect(decoded.customShortcuts.isEmpty)
        #expect(decoded.shortcut(for: .commandPalette)?.display == "⇧⌘P")
    }
}

@Suite("Enregistrement d'un raccourci")
struct ShortcutRecordingTests {
    @Test func specialKeysUseTheirCode() {
        #expect(KeyCombo.recorded(keyCode: 123, characters: "\u{F702}", modifiers: [.command]) == KeyCombo("left", [.command]))
        #expect(KeyCombo.recorded(keyCode: 36, characters: "\r", modifiers: [.control, .command])?.display == "⌃⌘↩")
        #expect(KeyCombo.recorded(keyCode: 97, characters: "\u{F709}", modifiers: [])?.display == "F6")
    }

    @Test func lettersAreLowercased() {
        #expect(KeyCombo.recorded(keyCode: 14, characters: "E", modifiers: [.shift, .command]) == KeyCombo("e", [.shift, .command]))
    }

    @Test func modifierAloneIsIgnored() {
        #expect(KeyCombo.recorded(keyCode: 56, characters: "", modifiers: [.shift]) == nil)
        #expect(KeyCombo.recorded(keyCode: 55, characters: nil, modifiers: [.command]) == nil)
    }
}
