import SwiftUI
import DesignSystem
import AIEngine

/// Panneau de conversation IA (côté droit). La conversation arrive à l'étape 6 ;
/// l'état d'Apple Intelligence affiché ici est déjà réel.
struct AIPanel: View {
    @ViewState private var status = AppleIntelligenceStatus.current()
    @ViewState private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(systemImage: "sparkles", title: Text(l: "ai.title")) {
                ProviderChip(status: status)
            }

            ContentUnavailableView {
                Label { Text(l: "ai.empty.title") } icon: { Image(systemName: "bubble.left.and.text.bubble.right") }
            } description: {
                Text(l: "ai.empty.message")
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                TextField(text: $draft, axis: .vertical) { Text(l: "ai.input.placeholder") }
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .disabled(true)
                Button {
                } label: {
                    Image(systemName: "arrow.up").fontWeight(.semibold)
                }
                .adaptiveGlassButtonStyle(prominent: true)
                .buttonBorderShape(.circle)
                .disabled(true)
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .adaptiveGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(10)
        }
        .glassPanel()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = AppleIntelligenceStatus.current()
        }
    }
}

private struct ProviderChip: View {
    let status: AppleIntelligenceStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(status == .available ? Palette.live : .orange).frame(width: 7, height: 7)
            Text(verbatim: "Apple Intelligence").font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .adaptiveGlass(in: Capsule())
        .help(statusDescription)
    }

    private var statusDescription: String {
        switch status {
        case .available: L("ai.status.available")
        case .deviceNotEligible: L("ai.status.notEligible")
        case .notEnabled: L("ai.status.notEnabled")
        case .modelNotReady: L("ai.status.notReady")
        case .unavailable: L("ai.status.unavailable")
        }
    }
}
