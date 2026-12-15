public import SwiftUI
import AppKit
import SettingsStore

/// Menus de l'application et raccourcis clavier.
/// Toutes ces actions se retrouvent aussi dans la palette de commandes (⇧⌘P).
public struct WorkbenchCommands: Commands {
    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button { OpenPanels.openAnything(in: model.workspace) { model.live.refresh() } } label: { Text(l: "menu.file.open") }
                .keyboardShortcut("o", modifiers: .command)
            Button { OpenPanels.openFolder(in: model.workspace) } label: { Text(l: "sidebar.openFolder") }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Menu {
                Button { if let document = model.workspace.selected { CodeExportPanels.exportHTML(document) } } label: {
                    Text(l: "export.html")
                }
                Button { if let document = model.workspace.selected { CodeExportPanels.exportPDF(document) } } label: {
                    Text(l: "export.pdf")
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button { model.presentSnapshot() } label: { Text(l: "export.snapshot") }
                    .keyboardShortcut("e", modifiers: [.command, .option, .shift])
            } label: { Text(l: "menu.export") }
            .disabled(model.workspace.selected == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button { togglePalette(.commands) } label: { Text(l: "palette.commands") }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Button { togglePalette(.files) } label: { Text(l: "palette.quickOpen") }
                .keyboardShortcut("p", modifiers: .command)
        }
        CommandGroup(replacing: .saveItem) {
            Button { model.workspace.saveAll() } label: { Text(l: "menu.file.save") }
                .keyboardShortcut("s", modifiers: .command)
            Button {
                if let id = model.workspace.selectedID {
                    model.workspace.close(id)
                    model.live.refresh()
                }
            } label: { Text(l: "tab.close") }
            .keyboardShortcut("w", modifiers: [.command, .option])
            .disabled(model.workspace.selectedID == nil)
            Divider()
            Button { model.history.show() } label: { Text(l: "history.open") }
                .keyboardShortcut("h", modifiers: [.command, .control])
                .disabled(model.workspace.selected == nil)
        }

        CommandGroup(after: .textEditing) {
            Menu {
                foldButton("menu.fold.fold", #selector(CodeNSTextView.foldAtCursor(_:)), .leftArrow, [.command, .option])
                foldButton("menu.fold.unfold", #selector(CodeNSTextView.unfoldAtCursor(_:)), .rightArrow, [.command, .option])
                Divider()
                foldButton("menu.fold.foldAll", #selector(CodeNSTextView.foldAll(_:)), .leftArrow, [.command, .option, .shift])
                foldButton("menu.fold.unfoldAll", #selector(CodeNSTextView.unfoldAll(_:)), .rightArrow, [.command, .option, .shift])
            } label: { Text(l: "menu.fold") }
            Menu {
                foldButton("menu.cursors.nextOccurrence", #selector(CodeNSTextView.selectNextOccurrence(_:)), "d", [.command])
                foldButton("menu.cursors.allOccurrences", #selector(CodeNSTextView.selectAllOccurrences(_:)), "l", [.command, .shift])
                Divider()
                foldButton("menu.cursors.addAbove", #selector(CodeNSTextView.addCaretAbove(_:)), .upArrow, [.command, .option])
                foldButton("menu.cursors.addBelow", #selector(CodeNSTextView.addCaretBelow(_:)), .downArrow, [.command, .option])
            } label: { Text(l: "menu.cursors") }
            Divider()
            foldButton("editor.formatDocument", #selector(CodeNSTextView.formatDocument(_:)), "f", [.shift, .option])
            Button { NSApp?.sendAction(#selector(CodeNSTextView.fixLintProblems(_:)), to: nil, from: nil) } label: {
                Text(l: "editor.fixProblems")
            }
        }

        CommandGroup(before: .sidebar) {
            Toggle(isOn: layoutBinding(\.showSidebar)) { Text(l: "toolbar.sidebar") }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Toggle(isOn: layoutBinding(\.showCode)) { Text(l: "center.code") }
            Toggle(isOn: layoutBinding(\.showPreview)) { Text(l: "toolbar.preview") }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Toggle(isOn: layoutBinding(\.showBottomPanel)) { Text(l: "toolbar.bottom") }
                .keyboardShortcut("`", modifiers: .control)
            Toggle(isOn: layoutBinding(\.showAIPanel)) { Text(l: "toolbar.ai") }
                .keyboardShortcut("i", modifiers: [.command, .control])
                .disabled(!model.settings.values.aiEnabled)
            Menu {
                ForEach(Array(LayoutPreset.allCases.enumerated()), id: \.element) { index, preset in
                    Button { model.layout.apply(preset) } label: { presetName(preset) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .control])
                }
            } label: { Text(l: "layout.presets") }
            Toggle(isOn: Binding(get: { model.layout.isFocusMode }, set: { _ in model.layout.toggleFocusMode() })) {
                Text(l: "focus.mode")
            }
            .keyboardShortcut(.return, modifiers: [.command, .control])
            Divider()
        }

        CommandMenu(Text(l: "menu.run")) {
            Toggle(isOn: settingsBinding(\.liveModeEnabled)) { Text(l: "menu.run.live") }
                .keyboardShortcut("l", modifiers: [.command, .control])
            Toggle(isOn: Binding(
                get: { !model.settings.values.previewUpdatesLive },
                set: { model.settings.values.previewUpdatesLive = !$0 }
            )) { Text(l: "menu.run.manualPreview") }
            Divider()
            Button { model.live.runManually() } label: { Text(l: "run.run") }
                .keyboardShortcut("r", modifiers: .command)
            Button { model.live.stop() } label: { Text(l: "run.stop") }
                .keyboardShortcut(".", modifiers: .command)
            Divider()
            Button { model.packages.present() } label: { Text(l: "packages.open") }
            Divider()
            Button { model.runTests() } label: { Text(l: "tests.runAll") }
                .keyboardShortcut("u", modifiers: .command)
                .disabled(!model.tests.isAvailable)
            Button { model.runTests(currentFile: true) } label: { Text(l: "tests.runFile") }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(!model.tests.canRunCurrentFile)
        }

        CommandMenu(Text(l: "menu.debug")) {
            Button { model.startDebugging() } label: { Text(l: "debug.start") }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!model.debugger.isAvailable || model.workspace.selected?.language != .python)
            Divider()
            Button { model.debugger.send(.resume) } label: { Text(l: "debug.continue") }
                .keyboardShortcut("y", modifiers: [.command, .control])
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.send(.stepOver) } label: { Text(l: "debug.stepOver") }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!)), modifiers: [])
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.send(.stepInto) } label: { Text(l: "debug.stepInto") }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF7FunctionKey)!)), modifiers: [])
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.send(.stepOut) } label: { Text(l: "debug.stepOut") }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF8FunctionKey)!)), modifiers: [])
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.stop() } label: { Text(l: "debug.stop") }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(!model.debugger.isActive)
            Divider()
            Button {
                if let id = model.workspace.selectedID { model.debugger.clearBreakpoints(in: id) }
            } label: { Text(l: "debug.clearBreakpoints") }
        }
    }

    private func togglePalette(_ mode: PaletteModel.Mode) {
        model.palette.toggle(mode, root: model.workspace.projectRoot ?? model.workspace.directory)
    }

    /// Action de repli envoyée à l'éditeur qui a le focus.
    private func foldButton(_ key: LocalizedStringKey, _ action: Selector, _ arrow: KeyEquivalent, _ modifiers: EventModifiers) -> some View {
        Button { NSApp.sendAction(action, to: nil, from: nil) } label: { Text(l: key) }
            .keyboardShortcut(arrow, modifiers: modifiers)
    }

    private func layoutBinding(_ keyPath: WritableKeyPath<WorkspaceLayout, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.layout.layout[keyPath: keyPath] },
            set: { model.layout.layout[keyPath: keyPath] = $0 }
        )
    }

    private func settingsBinding(_ keyPath: WritableKeyPath<SettingsValues, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.settings.values[keyPath: keyPath] },
            set: { model.settings.values[keyPath: keyPath] = $0 }
        )
    }
}
