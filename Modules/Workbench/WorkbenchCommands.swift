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
                .shortcut(.open, in: values)
            Button { OpenPanels.openFolder(in: model.workspace) } label: { Text(l: "sidebar.openFolder") }
                .shortcut(.openFolder, in: values)
            Divider()
            Menu {
                Button { if let document = model.workspace.selected { CodeExportPanels.exportHTML(document) } } label: {
                    Text(l: "export.html")
                }
                .shortcut(.exportHTML, in: values)
                Button { if let document = model.workspace.selected { CodeExportPanels.exportPDF(document) } } label: {
                    Text(l: "export.pdf")
                }
                .shortcut(.exportPDF, in: values)
                Divider()
                Button { model.presentSnapshot() } label: { Text(l: "export.snapshot") }
                    .shortcut(.exportSnapshot, in: values)
            } label: { Text(l: "menu.export") }
            .disabled(model.workspace.selected == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button { togglePalette(.commands) } label: { Text(l: "palette.commands") }
                .shortcut(.commandPalette, in: values)
            Button { togglePalette(.files) } label: { Text(l: "palette.quickOpen") }
                .shortcut(.quickOpen, in: values)
        }
        CommandGroup(replacing: .saveItem) {
            Button { model.workspace.saveAll() } label: { Text(l: "menu.file.save") }
                .shortcut(.save, in: values)
            Button {
                if let id = model.workspace.selectedID {
                    model.workspace.close(id)
                    model.live.refresh()
                }
            } label: { Text(l: "tab.close") }
            .shortcut(.closeTab, in: values)
            .disabled(model.workspace.selectedID == nil)
            Divider()
            Button { model.history.show() } label: { Text(l: "history.open") }
                .shortcut(.history, in: values)
                .disabled(model.workspace.selected == nil)
        }

        CommandGroup(after: .textEditing) {
            Menu {
                foldButton("menu.fold.fold", #selector(CodeNSTextView.foldAtCursor(_:)), .fold)
                foldButton("menu.fold.unfold", #selector(CodeNSTextView.unfoldAtCursor(_:)), .unfold)
                Divider()
                foldButton("menu.fold.foldAll", #selector(CodeNSTextView.foldAll(_:)), .foldAll)
                foldButton("menu.fold.unfoldAll", #selector(CodeNSTextView.unfoldAll(_:)), .unfoldAll)
            } label: { Text(l: "menu.fold") }
            Menu {
                foldButton("menu.cursors.nextOccurrence", #selector(CodeNSTextView.selectNextOccurrence(_:)), .nextOccurrence)
                foldButton("menu.cursors.allOccurrences", #selector(CodeNSTextView.selectAllOccurrences(_:)), .allOccurrences)
                Divider()
                foldButton("menu.cursors.addAbove", #selector(CodeNSTextView.addCaretAbove(_:)), .addCaretAbove)
                foldButton("menu.cursors.addBelow", #selector(CodeNSTextView.addCaretBelow(_:)), .addCaretBelow)
            } label: { Text(l: "menu.cursors") }
            Divider()
            foldButton("editor.formatDocument", #selector(CodeNSTextView.formatDocument(_:)), .formatDocument)
            Button { NSApp?.sendAction(#selector(CodeNSTextView.fixLintProblems(_:)), to: nil, from: nil) } label: {
                Text(l: "editor.fixProblems")
            }
            .shortcut(.fixProblems, in: values)
        }

        CommandGroup(before: .sidebar) {
            Toggle(isOn: layoutBinding(\.showSidebar)) { Text(l: "toolbar.sidebar") }
                .shortcut(.toggleSidebar, in: values)
            Toggle(isOn: layoutBinding(\.showCode)) { Text(l: "center.code") }
                .shortcut(.toggleCode, in: values)
            Toggle(isOn: layoutBinding(\.showPreview)) { Text(l: "toolbar.preview") }
                .shortcut(.togglePreview, in: values)
            Toggle(isOn: layoutBinding(\.showBottomPanel)) { Text(l: "toolbar.bottom") }
                .shortcut(.toggleBottomPanel, in: values)
            Toggle(isOn: layoutBinding(\.showAIPanel)) { Text(l: "toolbar.ai") }
                .shortcut(.toggleAI, in: values)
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
            .shortcut(.focusMode, in: values)
            Toggle(isOn: Binding(get: { model.workspace.splitID != nil }, set: { _ in model.workspace.toggleSplit() })) {
                Text(l: "editor.split")
            }
            .shortcut(.splitEditor, in: values)
            .disabled(model.workspace.splittableDocuments.isEmpty)
            Divider()
        }

        CommandMenu(Text(l: "menu.run")) {
            Toggle(isOn: settingsBinding(\.liveModeEnabled)) { Text(l: "menu.run.live") }
                .shortcut(.liveMode, in: values)
            Toggle(isOn: Binding(
                get: { !model.settings.values.previewUpdatesLive },
                set: { model.settings.values.previewUpdatesLive = !$0 }
            )) { Text(l: "menu.run.manualPreview") }
            Divider()
            Button { model.live.runManually() } label: { Text(l: "run.run") }
                .shortcut(.run, in: values)
            Button { model.live.stop() } label: { Text(l: "run.stop") }
                .shortcut(.stop, in: values)
            Divider()
            Button { model.packages.present() } label: { Text(l: "packages.open") }
                .shortcut(.packages, in: values)
            Divider()
            Button { model.runTests() } label: { Text(l: "tests.runAll") }
                .shortcut(.runAllTests, in: values)
                .disabled(!model.tests.isAvailable)
            Button { model.runTests(currentFile: true) } label: { Text(l: "tests.runFile") }
                .shortcut(.runFileTests, in: values)
                .disabled(!model.tests.canRunCurrentFile)
        }

        CommandMenu(Text(l: "menu.debug")) {
            Button { model.startDebugging() } label: { Text(l: "debug.start") }
                .shortcut(.debugStart, in: values)
                .disabled(!model.debugger.isAvailable || model.workspace.selected?.language != .python)
            Divider()
            Button { model.debugger.send(.resume) } label: { Text(l: "debug.continue") }
                .shortcut(.debugContinue, in: values)
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.send(.stepOver) } label: { Text(l: "debug.stepOver") }
                .shortcut(.stepOver, in: values)
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.send(.stepInto) } label: { Text(l: "debug.stepInto") }
                .shortcut(.stepInto, in: values)
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.send(.stepOut) } label: { Text(l: "debug.stepOut") }
                .shortcut(.stepOut, in: values)
                .disabled(!model.debugger.isPaused)
            Button { model.debugger.stop() } label: { Text(l: "debug.stop") }
                .shortcut(.debugStop, in: values)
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
    private func foldButton(_ key: LocalizedStringKey, _ action: Selector, _ shortcut: ShortcutAction) -> some View {
        Button { NSApp.sendAction(action, to: nil, from: nil) } label: { Text(l: key) }
            .shortcut(shortcut, in: values)
    }

    /// Réglages en vigueur : les raccourcis choisis par l'utilisateur.
    private var values: SettingsValues { model.settings.values }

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
