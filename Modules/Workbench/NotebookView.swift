import SwiftUI
import AppKit
import Core
import DesignSystem
import SettingsStore
import Execution

/// Un notebook Jupyter (`.ipynb`) affiché en cellules : code coloré, texte Markdown
/// mis en forme, sorties (texte, images, erreurs).
///
/// Le texte JSON de l'onglet reste la vérité : l'IA qui écrit dans l'onglet,
/// la vue JSON et le rechargement du fichier mettent les cellules à jour.
struct NotebookView: View {
    let document: EditorDocument

    @Environment(NotebookStore.self) private var notebooks
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let editor = notebooks.editor(for: document.id)
        Group {
            if let notebook = editor.notebook {
                VStack(spacing: 0) {
                    NotebookToolbar(editor: editor, notebook: notebook)
                    cells(notebook, editor: editor)
                }
            } else if let error = editor.parseError {
                ContentUnavailableView {
                    Label { Text(l: "notebook.error.title") } icon: { Image(systemName: "exclamationmark.triangle") }
                } description: {
                    Text(verbatim: Self.message(for: error))
                } actions: {
                    Button(L("notebook.showJSON")) { editor.showsRawText = true }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.editorBackground)
        .onAppear { editor.sync(text: document.text) }
        .onChange(of: document.text) { _, text in editor.sync(text: text) }
        .onDisappear { editor.flush() }
    }

    private func cells(_ notebook: Notebook, editor: NotebookEditor) -> some View {
        let syntax = SyntaxLanguage(fileName: "cell." + Self.fileExtension(for: notebook.language))
        let fontSize = settings.values.editorFontSize
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(notebook.cells.enumerated()), id: \.element.id) { index, cell in
                        NotebookCellView(
                            cell: cell,
                            syntax: syntax,
                            fontSize: fontSize,
                            isSelected: editor.selectedCellID == cell.id,
                            isEditingMarkdown: editor.editingMarkdown.contains(cell.id),
                            canMoveUp: index > 0,
                            canMoveDown: index < notebook.cells.count - 1,
                            wantsFocus: editor.focusRequest == cell.id,
                            isRunning: editor.pendingCells.contains(cell.id),
                            note: editor.cellNotes[cell.id],
                            inputRequest: editor.inputRequest?.cellID == cell.id ? editor.inputRequest : nil,
                            canRun: editor.canRun,
                            editor: editor
                        )
                        .equatable()
                        .id(cell.id)
                    }
                    NotebookAddButtons(editor: editor, after: notebook.cells.last?.id)
                        .padding(.leading, NotebookCellView.gutterWidth + 6)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .onChange(of: editor.focusRequest) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    static func message(for error: Notebook.ParseError) -> String {
        switch error {
        case .invalidJSON: L("notebook.error.invalidJSON")
        case .notANotebook: L("notebook.error.notANotebook")
        case .unsupportedFormat(let version): String(format: L("notebook.error.unsupported %lld"), version)
        }
    }

    /// Extension utilisée pour choisir la coloration des cellules de code.
    static func fileExtension(for language: String) -> String {
        switch language.lowercased() {
        case "python", "python3": "py"
        case "javascript", "js": "js"
        case "typescript": "ts"
        case "rust": "rs"
        case "c++", "cpp": "cpp"
        case "bash", "sh", "shell": "sh"
        case let other: other
        }
    }
}

// MARK: - Barre d'outils

/// Au-dessus du JSON brut d'un notebook : revenir aux cellules.
struct NotebookRawBar: View {
    let editor: NotebookEditor

    var body: some View {
        HStack {
            Image(systemName: "curlybraces").foregroundStyle(.secondary)
            Text(verbatim: "JSON").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            Button {
                editor.showsRawText = false
            } label: {
                Label { Text(l: "notebook.showCells") } icon: { Image(systemName: "book.pages") }
            }
            .buttonStyle(.borderless)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(Palette.editorChrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

private struct NotebookToolbar: View {
    let editor: NotebookEditor
    let notebook: Notebook

    var body: some View {
        HStack(spacing: 10) {
            NotebookAddButtons(editor: editor, after: editor.selectedCellID)
            Divider().frame(height: 16)
            runButtons
            Spacer(minLength: 8)
            if editor.pythonMissing {
                Label { Text(l: "notebook.kernel.noPython") } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
            kernelStatus
            Button {
                editor.clearAllOutputs()
            } label: {
                Label { Text(l: "notebook.clearOutputs") } icon: { Image(systemName: "eraser") }
            }
            .disabled(!notebook.cells.contains { !$0.outputs.isEmpty || $0.executionCount != nil })
            Button {
                editor.flush()
                editor.showsRawText = true
            } label: {
                Image(systemName: "curlybraces")
            }
            .help(L("notebook.showJSON"))
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Palette.editorChrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private var kernelName: String {
        notebook.metadata["kernelspec"]?["display_name"]?.stringValue ?? notebook.language.capitalized
    }

    @ViewBuilder private var runButtons: some View {
        let unsupported = !editor.canRun
        Button {
            editor.flush()
            editor.runAll()
        } label: {
            Label { Text(l: "notebook.runAll") } icon: { Image(systemName: "play.fill") }
        }
        .disabled(unsupported || !notebook.cells.contains { $0.kind == .code })
        .help(unsupported ? L("notebook.kernel.unsupported") : L("notebook.runAll.help"))
        Button {
            editor.interrupt()
        } label: {
            Image(systemName: "stop.fill")
        }
        .disabled(!editor.isBusy)
        .help(L("notebook.interrupt"))
        Button {
            editor.restartKernel()
        } label: {
            Image(systemName: "arrow.counterclockwise")
        }
        .disabled(!editor.hasKernel)
        .help(L("notebook.restart"))
    }

    /// Nom du noyau et pastille : occupé (orange), prêt (vert), arrêté (gris).
    private var kernelStatus: some View {
        let (color, key): (Color, String) =
            if editor.isBusy { (.orange, "notebook.kernel.busy") }
            else if editor.hasKernel { (.green, "notebook.kernel.idle") }
            else { (.secondary, "notebook.kernel.off") }
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(verbatim: kernelName)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .help(L(dynamic: key))
    }
}

private struct NotebookAddButtons: View {
    let editor: NotebookEditor
    let after: NotebookCell.ID?

    var body: some View {
        HStack(spacing: 10) {
            Button {
                editor.insertCell(.code, after: after)
            } label: {
                Label { Text(l: "notebook.addCode") } icon: { Image(systemName: "plus") }
            }
            Button {
                editor.insertCell(.markdown, after: after)
            } label: {
                Label { Text(l: "notebook.addMarkdown") } icon: { Image(systemName: "text.alignleft") }
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }
}

// MARK: - Cellule

/// Une cellule. `Equatable` : pendant la frappe, seule la cellule modifiée est redessinée.
private struct NotebookCellView: View, Equatable {
    static let gutterWidth: CGFloat = 52

    let cell: NotebookCell
    let syntax: SyntaxLanguage
    let fontSize: Double
    let isSelected: Bool
    let isEditingMarkdown: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let wantsFocus: Bool
    let isRunning: Bool
    let note: KernelCellStatus?
    let inputRequest: NotebookInputRequest?
    let canRun: Bool
    let editor: NotebookEditor

    @ViewState private var isHovered = false

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cell == rhs.cell && lhs.syntax == rhs.syntax && lhs.fontSize == rhs.fontSize
            && lhs.isSelected == rhs.isSelected && lhs.isEditingMarkdown == rhs.isEditingMarkdown
            && lhs.canMoveUp == rhs.canMoveUp && lhs.canMoveDown == rhs.canMoveDown
            && lhs.wantsFocus == rhs.wantsFocus && lhs.isRunning == rhs.isRunning
            && lhs.note == rhs.note && lhs.inputRequest == rhs.inputRequest
            && lhs.canRun == rhs.canRun && lhs.editor === rhs.editor
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            gutter
                .frame(width: Self.gutterWidth, alignment: .trailing)
                .padding(.top, 9)
            VStack(alignment: .leading, spacing: 0) {
                input
                if cell.kind == .code, !cell.outputs.isEmpty || note != nil || inputRequest != nil {
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                    VStack(alignment: .leading, spacing: 8) {
                        if !cell.outputs.isEmpty {
                            NotebookOutputsView(outputs: cell.outputs, fontSize: fontSize)
                                .equatable()
                        }
                        if let inputRequest {
                            NotebookInputField(request: inputRequest, fontSize: fontSize, editor: editor)
                                .id(inputRequest.prompt)
                        }
                        if let note {
                            Label {
                                Text(l: note == .dead ? "notebook.run.dead" : "notebook.run.cancelled")
                            } icon: {
                                Image(systemName: note == .dead ? "bolt.slash" : "forward.end")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background, in: shape)
            .overlay {
                shape.strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.85) : Palette.hairline,
                    lineWidth: isSelected ? 1.5 : 1
                )
            }
            .overlay(alignment: .topTrailing) {
                if isHovered || isSelected { toolbar.padding(5) }
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .simultaneousGesture(TapGesture().onEnded { editor.select(cell.id) })
    }

    private var background: Color {
        switch cell.kind {
        case .code: Palette.editorChrome
        case .markdown: isEditingMarkdown ? Palette.editorChrome : .clear
        case .raw: Palette.editorChrome.opacity(0.5)
        }
    }

    @ViewBuilder private var gutter: some View {
        if cell.kind == .code {
            Text(verbatim: isRunning ? "[*]:" : "[\(cell.executionCount.map(String.init) ?? " ")]:")
                .font(.system(size: max(fontSize - 2, 9), design: .monospaced))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
        }
    }

    @ViewBuilder private var input: some View {
        if cell.kind == .markdown, !isEditingMarkdown {
            Group {
                if cell.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(l: "notebook.markdown.placeholder")
                        .foregroundStyle(.tertiary)
                } else {
                    NotebookMarkdownView(source: cell.source, fontSize: fontSize)
                        .equatable()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { editor.editMarkdown(cell.id) }
        } else {
            CellTextView(
                text: cell.source,
                syntax: cell.kind == .code ? syntax : cell.kind == .markdown ? .markdown : .plain,
                fontSize: fontSize,
                isSelected: isSelected,
                wantsFocus: wantsFocus,
                onChange: { [editor, id = cell.id] text in editor.setSource(text, of: id) },
                onFocus: { [editor, id = cell.id] in editor.select(id) },
                onShiftReturn: { [editor, id = cell.id] in editor.runAndAdvance(id) },
                onCommandReturn: { [editor, id = cell.id] in editor.run([id]) },
                onEscape: { [editor, id = cell.id] in editor.finishMarkdown(id) },
                onFocusHandled: { [editor] in editor.focusRequest = nil }
            )
        }
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            Menu {
                ForEach(NotebookCell.Kind.allCases, id: \.self) { kind in
                    Button {
                        editor.setKind(kind, of: cell.id)
                    } label: {
                        if kind == cell.kind {
                            Label { Text(l: kind.titleKey) } icon: { Image(systemName: "checkmark") }
                        } else {
                            Text(l: kind.titleKey)
                        }
                    }
                }
            } label: {
                Text(l: cell.kind.titleKey)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("notebook.cell.type"))
            if cell.kind == .code {
                toolButton(
                    isRunning ? "hourglass" : "play.fill",
                    help: canRun ? L("notebook.cell.run") : L("notebook.kernel.unsupported"),
                    enabled: canRun && !isRunning
                ) {
                    editor.run([cell.id])
                }
            }
            toolButton("arrow.up", help: L("notebook.cell.moveUp"), enabled: canMoveUp) {
                editor.moveCell(cell.id, by: -1)
            }
            toolButton("arrow.down", help: L("notebook.cell.moveDown"), enabled: canMoveDown) {
                editor.moveCell(cell.id, by: 1)
            }
            toolButton("trash", help: L("notebook.cell.delete"), enabled: true) {
                editor.deleteCell(cell.id)
            }
        }
        .font(.caption)
        .controlSize(.small)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Palette.hairline) }
    }

    private func toolButton(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 18, height: 16)
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(help)
    }
}

private extension NotebookCell.Kind {
    var titleKey: LocalizedStringKey {
        switch self {
        case .code: "notebook.cell.code"
        case .markdown: "notebook.cell.markdown"
        case .raw: "notebook.cell.raw"
        }
    }
}

// MARK: - Markdown mis en forme

private struct NotebookMarkdownView: View, Equatable {
    let source: String
    let fontSize: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownBlock.parse(source).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .font(.system(size: fontSize + 1))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(Self.inline(text))
                .font(.system(size: fontSize + CGFloat(max(0, 12 - 2 * level)), weight: level <= 2 ? .bold : .semibold))
                .padding(.top, level <= 2 ? 4 : 0)
        case .paragraph(let text):
            Text(Self.inline(text))
        case .listItem(let marker, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: marker)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 14, alignment: .trailing)
                Text(Self.inline(text))
            }
            .padding(.leading, CGFloat(depth) * 18)
        case .quote(let text):
            Text(Self.inline(text))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(.tertiary).frame(width: 3)
                }
        case .code(_, let text):
            Text(verbatim: text)
                .font(.system(size: fontSize, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.editorChrome, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .rule:
            Rectangle().fill(Palette.hairline).frame(height: 1)
        }
    }

    /// Gras, italique, `code` et liens à l'intérieur d'une ligne.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

// MARK: - Sorties

/// Les sorties d'une cellule de code : texte, valeurs, images, erreurs.
struct NotebookOutputsView: View, Equatable {
    /// Au-delà, le texte d'une sortie est coupé (un print dans une boucle géante).
    static let maxCharacters = 50_000

    let outputs: [NotebookOutput]
    let fontSize: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(outputs.enumerated()), id: \.offset) { _, output in
                outputView(output)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder private func outputView(_ output: NotebookOutput) -> some View {
        switch output.kind {
        case .stream(let name, let text):
            monospaced(NotebookOutput.strippingANSI(text))
                .foregroundStyle(name == "stderr" ? Color.red : Color.primary)
        case .error:
            monospaced(output.errorText ?? "")
                .foregroundStyle(Color.red)
        case .executeResult, .displayData:
            richOutput(output)
        case .other:
            unsupported
        }
    }

    @ViewBuilder private func richOutput(_ output: NotebookOutput) -> some View {
        if let image = Self.image(in: output) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: min(image.size.width, 900))
        } else if let markdown = output.text(for: "text/markdown") {
            NotebookMarkdownView(source: markdown, fontSize: fontSize)
        } else if let plain = output.text(for: "text/plain") {
            monospaced(plain)
        } else {
            unsupported
        }
    }

    private static func image(in output: NotebookOutput) -> NSImage? {
        for mime in ["image/png", "image/jpeg"] {
            if let data = output.imageData(for: mime), let image = NSImage(data: data) { return image }
        }
        if let svg = output.text(for: "image/svg+xml"), let image = NSImage(data: Data(svg.utf8)) { return image }
        return nil
    }

    @ViewBuilder private func monospaced(_ text: String) -> some View {
        let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: String(trimmed.prefix(Self.maxCharacters)))
                .font(.system(size: max(fontSize - 1, 9), design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
            if trimmed.count > Self.maxCharacters {
                Text(l: "notebook.output.truncated")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var unsupported: some View {
        Text(l: "notebook.output.unsupported")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Éditeur de texte d'une cellule

/// Un petit éditeur AppKit par cellule : coloration, annuler, hauteur qui suit le texte.
// MARK: - Réponse à input()

/// Champ affiché sous une cellule qui attend `input()` ; ↩ envoie la réponse au noyau.
private struct NotebookInputField: View {
    let request: NotebookInputRequest
    let fontSize: Double
    let editor: NotebookEditor

    @ViewState private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            if !request.prompt.isEmpty {
                Text(verbatim: request.prompt)
                    .foregroundStyle(.secondary)
            }
            Group {
                if request.password {
                    SecureField(L("notebook.input.placeholder"), text: $text)
                } else {
                    TextField(L("notebook.input.placeholder"), text: $text)
                }
            }
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit { editor.provideInput(text) }
            Button {
                editor.provideInput(text)
            } label: {
                Image(systemName: "return")
            }
            .buttonStyle(.borderless)
            .help(L("notebook.input.send"))
        }
        .font(.system(size: fontSize, design: .monospaced))
        .onAppear { focused = true }
    }
}

private struct CellTextView: NSViewRepresentable {
    let text: String
    let syntax: SyntaxLanguage
    let fontSize: Double
    let isSelected: Bool
    let wantsFocus: Bool
    let onChange: @MainActor (String) -> Void
    let onFocus: @MainActor () -> Void
    let onShiftReturn: @MainActor () -> Void
    let onCommandReturn: @MainActor () -> Void
    let onEscape: @MainActor () -> Void
    let onFocusHandled: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> CellNSTextView {
        let textView = CellNSTextView(usingTextLayoutManager: false)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 4
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.insertionPointColor = .controlAccentColor
        textView.textColor = .textColor
        textView.delegate = context.coordinator

        let highlighter = context.coordinator.highlighter
        highlighter.font = Self.font(fontSize)
        highlighter.language = syntax
        textView.typingAttributes = [.font: highlighter.font, .foregroundColor: NSColor.textColor]
        textView.textStorage?.delegate = highlighter
        textView.string = text
        textView.undoManager?.removeAllActions()
        return textView
    }

    func updateNSView(_ textView: CellNSTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        textView.onFocus = onFocus
        textView.onShiftReturn = onShiftReturn
        textView.onCommandReturn = onCommandReturn
        textView.onEscape = onEscape

        let highlighter = coordinator.highlighter
        let font = Self.font(fontSize)
        if highlighter.font != font {
            highlighter.font = font
            textView.typingAttributes[.font] = font
            highlighter.highlightAll(textView.textStorage)
            textView.invalidateIntrinsicContentSize()
        }
        highlighter.language = syntax
        if highlighter.needsFullPass { highlighter.highlightAll(textView.textStorage) }

        if textView.string != text {
            // Texte changé ailleurs (IA, vue JSON) : on garde le curseur à peu près en place.
            coordinator.isApplying = true
            let selection = textView.selectedRange()
            textView.string = text
            let length = (text as NSString).length
            textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
            coordinator.isApplying = false
            textView.invalidateIntrinsicContentSize()
        }

        if wantsFocus {
            textView.requestFocus()
            Task { @MainActor in onFocusHandled() }
        } else if !isSelected, let window = textView.window, window.firstResponder === textView {
            // Une autre cellule (Markdown mis en forme) a été choisie : la frappe ne doit plus venir ici.
            Task { @MainActor in
                if window.firstResponder === textView { window.makeFirstResponder(nil) }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView textView: CellNSTextView, context: Context) -> CGSize? {
        guard let container = textView.textContainer, let layout = textView.layoutManager else { return nil }
        let proposed = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let width = max(proposed ?? max(textView.frame.width, 320), 60)
        let inset = textView.textContainerInset
        container.containerSize = NSSize(width: width - inset.width * 2, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        let line = layout.defaultLineHeight(for: Self.font(fontSize))
        return CGSize(width: width, height: ceil(max(used, line) + inset.height * 2))
    }

    private static func font(_ size: Double) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CellTextView
        let highlighter = SyntaxHighlighter()
        var isApplying = false

        init(_ parent: CellTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplying, let textView = notification.object as? NSTextView else { return }
            textView.invalidateIntrinsicContentSize()
            parent.onChange(textView.string)
        }
    }
}

/// NSTextView d'une cellule : signale le focus, ⇧↩ (exécuter et avancer), ⌘↩ (exécuter) et Échap.
final class CellNSTextView: NSTextView {
    var onFocus: (@MainActor () -> Void)?
    var onShiftReturn: (@MainActor () -> Void)?
    var onCommandReturn: (@MainActor () -> Void)?
    var onEscape: (@MainActor () -> Void)?
    private var pendingFocus = false

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    /// ⌘↩ passe par les raccourcis avant `keyDown` : on le prend ici quand la cellule a le focus.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if (event.keyCode == 36 || event.keyCode == 76), modifiers == .command,
           window?.firstResponder === self, let onCommandReturn {
            onCommandReturn()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if (event.keyCode == 36 || event.keyCode == 76), modifiers == .shift {
            onShiftReturn?()
            return
        }
        if event.keyCode == 53, modifiers.isEmpty, !hasMarkedText() {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    /// Prend le focus dès que la vue est dans une fenêtre (une cellule toute neuve n'y est pas encore).
    func requestFocus() {
        guard let window else {
            pendingFocus = true
            return
        }
        if window.firstResponder !== self { window.makeFirstResponder(self) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if pendingFocus, let window {
            pendingFocus = false
            window.makeFirstResponder(self)
        }
    }
}
