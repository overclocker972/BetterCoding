import SwiftUI
import Execution
import AppKit
import Core
import DesignSystem
import SettingsStore
import LivePreview
import AIEngine
import LanguageServer

/// Volet « code » : onglets des documents et éditeur. Fond opaque, jamais animé.
struct CodePane: View {
    /// Quand la fenêtre est étroite, code et aperçu partagent ce volet en onglets.
    @Binding var compactTab: CompactCenterTab?

    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AppSettings.self) private var settings
    @Environment(PreviewSession.self) private var preview
    @Environment(LayoutStore.self) private var layout
    @Environment(LiveCoordinator.self) private var live
    @Environment(AIChatModel.self) private var chat
    @Environment(GitModel.self) private var git
    @Environment(LanguageServerModel.self) private var languageServer
    @Environment(DebuggerModel.self) private var debugger
    @Environment(NotebookStore.self) private var notebooks
    /// Barre ⌘F de ce volet (garde le texte cherché d'un onglet à l'autre).
    @ViewState private var find = FindController()
    /// Barre ⌘F du second volet (éditeur scindé).
    @ViewState private var splitFind = FindController()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(workspace.documents) { document in
                            DocumentTab(
                                document: document,
                                isSelected: document.id == workspace.selectedID,
                                select: {
                                    workspace.select(document.id)
                                    live.refresh()
                                },
                                close: {
                                    workspace.close(document.id)
                                    live.refresh()
                                }
                            )
                            .contextMenu {
                                Button(L("tab.close")) { workspace.close(document.id); live.refresh() }
                                Button(L("tab.closeOthers")) { workspace.closeOthers(than: document.id); live.refresh() }
                                    .disabled(workspace.documents.count < 2)
                                Divider()
                                Button(L("file.revealInFinder")) {
                                    NSWorkspace.shared.activateFileViewerSelecting([document.url])
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                Spacer(minLength: 8)
                Button { workspace.toggleSplit() } label: {
                    Image(systemName: workspace.splitID == nil ? "rectangle.split.2x1" : "rectangle.split.2x1.fill")
                }
                .buttonStyle(.borderless)
                .help(L(workspace.splitID == nil ? "editor.split" : "editor.split.close"))
                .disabled(workspace.splittableDocuments.isEmpty)
                .padding(.trailing, 8)
                if let tab = compactTab {
                    Picker(selection: Binding(get: { tab }, set: { compactTab = $0 })) {
                        Text(l: "center.code").tag(CompactCenterTab.code)
                        Text(l: "center.preview").tag(CompactCenterTab.preview)
                    } label: { EmptyView() }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .padding(.trailing, 8)
                }
            }
            .frame(height: 38)
            .background(Palette.editorChrome)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }

            HStack(spacing: 0) {
                VStack(spacing: 0) { mainEditor }
                if let other = workspace.splitDocument {
                    Rectangle().fill(Palette.hairline).frame(width: 1)
                    splitPane(other)
                }
            }
        }
        .solidPanel()
    }

    /// Éditeur principal : document actif (notebook, code ou rien).
    @ViewBuilder private var mainEditor: some View {
        if let document = workspace.selected, document.language == .notebook,
           !notebooks.editor(for: document.id).showsRawText {
            NotebookView(document: document)
                .id(document.id)
        } else if let document = workspace.selected {
            if document.language == .notebook {
                NotebookRawBar(editor: notebooks.editor(for: document.id))
            }
            if find.isVisible {
                FindBar(controller: find)
            }
            CodeTextView(
                documentID: document.id,
                text: document.text,
                syntax: SyntaxLanguage(fileName: document.name),
                fontSize: settings.values.editorFontSize,
                softWrap: settings.values.editorSoftWrap,
                bracketColors: settings.values.editorBracketColors,
                showsMinimap: settings.values.editorShowMinimap,
                revealRequest: workspace.revealRequest,
                inlineValues: inlineValues(for: document),
                inlineValuesDimmed: live.inlineValues?.source != document.text,
                gitBase: git.baseContent(for: document.url),
                diagnostics: languageServer.diagnostics(for: document.url),
                breakpoints: document.language == .python ? debugger.breakpoints(in: document.id) : [],
                debugLine: debugger.pausedLine(in: document.id),
                onToggleBreakpoint: document.language == .python ? { line in
                    debugger.toggleBreakpoint(line: line, in: document.id)
                } : nil,
                onGoToDefinition: goToDefinitionHandler(for: document),
                onHover: hoverHandler(for: document),
                onRename: renameHandler(for: document),
                onRuff: ruffHandler(for: document),
                findController: find,
                onTextChange: { text in
                    workspace.updateText(text, for: document.id)
                    if document.language != .notebook { live.textDidChange() }
                },
                restoredViewState: workspace.viewState(for: document.id),
                onViewState: { id, state in workspace.rememberViewState(state, for: id) },
                onCursorLine: { line, causedByEdit in
                    workspace.cursorLine = line
                    // Code → aperçu : surligne l'élément quand on se déplace (pas pendant la frappe).
                    if !causedByEdit, layout.layout.showPreview { preview.highlight(line: line) }
                },
                onAIAction: settings.values.aiEditorMenuActive && chat.isAvailable ? { task, lines in
                    chat.requestEditorAction(task, lines: lines, workspace: workspace, settings: settings)
                } : nil,
                onRequestCompletion: completionHandler(fileName: document.name)
            )
        } else {
            ContentUnavailableView {
                Label { Text(l: "editor.empty.title") } icon: { Image(systemName: "doc.text") }
            } description: {
                Text(l: "editor.empty.message")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.editorBackground)
        }
    }

    /// Second volet : un autre document ouvert (ou le même), éditable à côté du premier.
    private func splitPane(_ document: EditorDocument) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(workspace.splittableDocuments) { candidate in
                        Button(candidate.name) { workspace.showInSplit(candidate.id) }
                    }
                } label: {
                    Text(document.name).font(.callout)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L("editor.split.choose"))
                Spacer(minLength: 4)
                Button { workspace.closeSplit() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help(L("editor.split.close"))
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Palette.editorChrome)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            if splitFind.isVisible {
                FindBar(controller: splitFind)
            }
            CodeTextView(
                documentID: document.id,
                text: document.text,
                syntax: SyntaxLanguage(fileName: document.name),
                fontSize: settings.values.editorFontSize,
                softWrap: settings.values.editorSoftWrap,
                bracketColors: settings.values.editorBracketColors,
                showsMinimap: false,
                revealRequest: nil,
                inlineValues: inlineValues(for: document),
                inlineValuesDimmed: live.inlineValues?.source != document.text,
                gitBase: git.baseContent(for: document.url),
                diagnostics: languageServer.diagnostics(for: document.url),
                breakpoints: document.language == .python ? debugger.breakpoints(in: document.id) : [],
                debugLine: debugger.pausedLine(in: document.id),
                onToggleBreakpoint: document.language == .python ? { line in
                    debugger.toggleBreakpoint(line: line, in: document.id)
                } : nil,
                onGoToDefinition: goToDefinitionHandler(for: document),
                onHover: hoverHandler(for: document),
                onRename: renameHandler(for: document),
                onRuff: ruffHandler(for: document),
                findController: splitFind,
                onTextChange: { text in
                    workspace.updateText(text, for: document.id)
                    live.textDidChange()
                },
                onCursorLine: { _, _ in },
                onRequestCompletion: completionHandler(fileName: document.name)
            )
        }
        .frame(minWidth: 220)
    }

    /// Valeurs du dernier rendu Python de ce document (rien si désactivé ou autre fichier).
    /// Suggestions grises de l'IA (texte fantôme) — nil si désactivé ou IA absente.
    private func completionHandler(fileName: String) -> (@MainActor (String, String) async -> String?)? {
        guard settings.values.aiInlineCompletionActive, chat.isAvailable else { return nil }
        let chat = chat
        return { before, after in
            await chat.inlineSuggestion(before: before, after: after, fileName: fileName)
        }
    }

    /// ⌘-clic / menu « Aller à la définition » — nil si aucun serveur de langage pour ce fichier.
    private func goToDefinitionHandler(for document: EditorDocument) -> ((Int, Int) -> Void)? {
        guard languageServer.isEnabled,
              LanguageServerCatalog.languageID(forExtension: document.url.pathExtension) != nil else { return nil }
        let languageServer = languageServer
        let url = document.url
        return { line, character in
            Task { @MainActor in
                if await !languageServer.goToDefinition(url: url, line: line, character: character) { NSSound.beep() }
            }
        }
    }

    /// Bulle d'aide au survol d'un symbole — nil si aucun serveur de langage pour ce fichier.
    private func hoverHandler(for document: EditorDocument) -> (@MainActor (Int, Int) async -> String?)? {
        guard settings.values.editorSymbolHover, goToDefinitionHandler(for: document) != nil else { return nil }
        let languageServer = languageServer
        let url = document.url
        return { line, character in
            await languageServer.hover(url: url, line: line, character: character)
        }
    }

    /// « Renommer le symbole… » dans tout le projet — nil si aucun serveur de langage pour ce fichier.
    private func renameHandler(for document: EditorDocument) -> ((Int, Int, String) -> Void)? {
        guard goToDefinitionHandler(for: document) != nil else { return nil }
        let languageServer = languageServer
        let url = document.url
        return { line, character, newName in
            Task { @MainActor in
                if await languageServer.rename(url: url, line: line, character: character, newName: newName) == 0 {
                    NSSound.beep()
                }
            }
        }
    }

    /// « Formater le document » / « Corriger les problèmes » : fichiers Python, si ruff est là.
    private func ruffHandler(for document: EditorDocument) -> (@MainActor (RuffTool.Action, String) async -> String?)? {
        guard languageServer.canUseRuff(document.url) else { return nil }
        let languageServer = languageServer
        let url = document.url
        return { action, text in await languageServer.ruff(action, url: url, text: text) }
    }

    private func inlineValues(for document: EditorDocument) -> [InlineValue] {
        guard settings.values.editorShowInlineValues, document.language == .python,
              let set = live.inlineValues, set.documentID == document.id else { return [] }
        return set.values
    }
}

enum CompactCenterTab: Hashable { case code, preview }

extension DocumentLanguage {
    /// Couleur de l'icône de l'onglet.
    var tint: Color {
        switch self {
        case .python: .yellow
        case .html: .orange
        case .notebook: .purple
        case .other: .secondary
        }
    }
}

private struct DocumentTab: View {
    let document: EditorDocument
    let isSelected: Bool
    let select: () -> Void
    let close: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: document.language.systemImage)
                .font(.caption)
                .foregroundStyle(document.language.tint)
            Text(verbatim: document.name).font(.callout).lineLimit(1)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isSelected || isHovered ? 1 : 0)
            .help(L("tab.close"))
            .accessibilityLabel(Text(l: "tab.close"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(maxHeight: .infinity)
        .background(isSelected ? Palette.editorBackground : .clear)
        .overlay(alignment: .top) {
            if isSelected { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { isHovered = $0 }
        .foregroundStyle(isSelected ? .primary : .secondary)
        .help(document.url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
