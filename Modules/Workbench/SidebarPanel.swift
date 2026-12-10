import SwiftUI
import DesignSystem

/// Barre latérale (explorateur de fichiers). Contenu réel à l'étape 2.
struct SidebarPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeader(systemImage: "folder", title: Text(l: "sidebar.title"))
            Spacer(minLength: 0)
            ContentUnavailableView {
                Label { Text(l: "sidebar.empty.title") } icon: { Image(systemName: "folder.badge.questionmark") }
            } description: {
                Text(l: "sidebar.empty.message")
            }
            Spacer(minLength: 0)
        }
        .glassPanel()
    }
}

/// En-tête commun aux panneaux.
struct PanelHeader<Trailing: View>: View {
    let systemImage: String
    let title: Text
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).foregroundStyle(.secondary)
            title.font(.headline)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(systemImage: String, title: Text) {
        self.init(systemImage: systemImage, title: title) { EmptyView() }
    }
}
