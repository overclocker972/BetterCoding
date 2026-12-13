import SwiftUI
import DesignSystem

/// Réglages > Raccourcis : liste en lecture seule des raccourcis clavier de l'app,
/// rangés par groupe. Elle reprend ceux déclarés dans `WorkbenchCommands`.
struct ShortcutsSettingsView: View {
    private struct Shortcut: Identifiable {
        let title: LocalizedStringKey
        let keys: String
        var id: String { keys }
    }

    private struct ShortcutGroup: Identifiable {
        let title: LocalizedStringKey
        let shortcuts: [Shortcut]
        var id: String { shortcuts.first?.keys ?? "" }
    }

    private var groups: [ShortcutGroup] {
        [
            ShortcutGroup(title: "shortcuts.group.file", shortcuts: [
                Shortcut(title: "menu.file.open", keys: "⌘O"),
                Shortcut(title: "sidebar.openFolder", keys: "⇧⌘O"),
                Shortcut(title: "menu.file.save", keys: "⌘S"),
                Shortcut(title: "tab.close", keys: "⌥⌘W"),
                Shortcut(title: "history.open", keys: "⌃⌘H"),
                Shortcut(title: "palette.quickOpen", keys: "⌘P"),
                Shortcut(title: "palette.commands", keys: "⇧⌘P"),
            ]),
            ShortcutGroup(title: "shortcuts.group.edit", shortcuts: [
                Shortcut(title: "menu.fold.fold", keys: "⌥⌘←"),
                Shortcut(title: "menu.fold.unfold", keys: "⌥⌘→"),
                Shortcut(title: "menu.fold.foldAll", keys: "⇧⌥⌘←"),
                Shortcut(title: "menu.fold.unfoldAll", keys: "⇧⌥⌘→"),
                Shortcut(title: "menu.cursors.nextOccurrence", keys: "⌘D"),
                Shortcut(title: "menu.cursors.allOccurrences", keys: "⇧⌘L"),
                Shortcut(title: "menu.cursors.addAbove", keys: "⌥⌘↑"),
                Shortcut(title: "menu.cursors.addBelow", keys: "⌥⌘↓"),
            ]),
            ShortcutGroup(title: "shortcuts.group.view", shortcuts: [
                Shortcut(title: "toolbar.sidebar", keys: "⌃⌘S"),
                Shortcut(title: "toolbar.preview", keys: "⌥⌘P"),
                Shortcut(title: "toolbar.bottom", keys: "⌃`"),
                Shortcut(title: "toolbar.ai", keys: "⌃⌘I"),
                Shortcut(title: "shortcuts.layoutPresets", keys: "⌃⌘1 … 9"),
                Shortcut(title: "focus.mode", keys: "⌃⌘↩"),
            ]),
            ShortcutGroup(title: "shortcuts.group.run", shortcuts: [
                Shortcut(title: "run.run", keys: "⌘R"),
                Shortcut(title: "run.stop", keys: "⌘."),
                Shortcut(title: "menu.run.live", keys: "⌃⌘L"),
                Shortcut(title: "tests.runAll", keys: "⌘U"),
                Shortcut(title: "tests.runFile", keys: "⇧⌘U"),
            ]),
            ShortcutGroup(title: "shortcuts.group.debug", shortcuts: [
                Shortcut(title: "debug.start", keys: "⇧⌘D"),
                Shortcut(title: "debug.continue", keys: "⌃⌘Y"),
                Shortcut(title: "debug.stepOver", keys: "F6"),
                Shortcut(title: "debug.stepInto", keys: "F7"),
                Shortcut(title: "debug.stepOut", keys: "F8"),
                Shortcut(title: "debug.stop", keys: "⇧⌘."),
            ]),
            ShortcutGroup(title: "shortcuts.group.git", shortcuts: [
                Shortcut(title: "git.commit", keys: "⌘↩"),
            ]),
        ]
    }

    var body: some View {
        Text(l: "shortcuts.intro").font(.callout).foregroundStyle(.secondary)
        ForEach(groups) { group in
            Section {
                ForEach(group.shortcuts) { shortcut in
                    LabeledContent {
                        Text(verbatim: shortcut.keys)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } label: {
                        Text(l: shortcut.title)
                    }
                }
            } header: {
                Text(l: group.title)
            }
        }
    }
}
