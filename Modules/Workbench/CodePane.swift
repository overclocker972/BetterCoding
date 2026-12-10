import SwiftUI
import DesignSystem
import SettingsStore
import LivePreview

/// Volet « code » : onglets des documents et éditeur. Fond opaque, jamais animé.
struct CodePane: View {
    /// Quand la fenêtre est étroite, code et aperçu partagent ce volet en onglets.
    @Binding var compactTab: CompactCenterTab?

    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AppSettings.self) private var settings
    @Environment(PreviewSession.self) private var preview
    @Environment(LayoutStore.self) private var layout
    @Environment(LiveCoordinator.self) private var live

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(workspace.documents) { document in
                    DocumentTab(document: document, isSelected: document.id == workspace.selectedID) {
                        workspace.select(document.id)
                        live.refresh()
                    }
                }
                Spacer(minLength: 8)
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

            let document = workspace.selected
            CodeTextView(
                documentID: document.id,
                text: document.text,
                language: document.language,
                fontSize: settings.values.editorFontSize,
                softWrap: settings.values.editorSoftWrap,
                revealRequest: workspace.revealRequest,
                onTextChange: { text in
                    workspace.updateText(text, for: document.id)
                    live.textDidChange()
                },
                onCursorLine: { line, causedByEdit in
                    workspace.cursorLine = line
                    // Code → aperçu : surligne l'élément quand on se déplace (pas pendant la frappe).
                    if !causedByEdit, layout.layout.showPreview { preview.highlight(line: line) }
                }
            )
        }
        .solidPanel()
    }
}

enum CompactCenterTab: Hashable { case code, preview }

private struct DocumentTab: View {
    let document: EditorDocument
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: document.language.systemImage)
                    .font(.caption)
                    .foregroundStyle(document.language == .python ? .yellow : .orange)
                Text(verbatim: document.name).font(.callout)
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
            .background(isSelected ? Palette.editorBackground : .clear)
            .overlay(alignment: .top) {
                if isSelected { Rectangle().fill(Color.accentColor).frame(height: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? .primary : .secondary)
    }
}
