import SwiftUI
import DesignSystem
import AIEngine

/// Panneau de conversation IA (côté droit). La conversation arrive à l'étape 6 ;
/// l'état d'Apple Intelligence affiché ici est déjà réel.
struct AIPanel: View {
    @Environment(WorkspaceSession.self) private var workspace
    @ViewState private var status = AppleIntelligenceStatus.current()
    @ViewState private var chat = AIChatModel()

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(systemImage: "sparkles", title: Text(l: "ai.title")) {
                HStack(spacing: 8) {
                    Toggle(isOn: $chat.codingMode) { Text("Code") }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    ProviderChip(status: status)
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if chat.messages.isEmpty {
                        ContentUnavailableView {
                            Label { Text(l: "ai.empty.title") } icon: { Image(systemName: "bubble.left.and.text.bubble.right") }
                        } description: {
                            Text(l: "ai.empty.message")
                        }
                    } else {
                        ForEach(chat.messages) { message in
                            HStack {
                                if message.role == .assistant { Spacer(minLength: 0) }
                                Text(message.text)
                                    .padding(8)
                                    .background(message.role == .user ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                                if message.role == .user { Spacer(minLength: 0) }
                            }
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                TextField(text: $chat.draft, axis: .vertical) { Text(l: "ai.input.placeholder") }
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .disabled(!chat.isAvailable || chat.isGenerating)
                Button {
                    Task { await chat.send() }
                } label: {
                    Image(systemName: chat.isGenerating ? "hourglass" : "arrow.up").fontWeight(.semibold)
                }
                .adaptiveGlassButtonStyle(prominent: true)
                .buttonBorderShape(.circle)
                .disabled(!chat.isAvailable || chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.isGenerating)
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .adaptiveGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(10)
        }
        .glassPanel()
        .onAppear { syncContext() }
        .onChange(of: workspace.selected?.id) { syncContext() }
        .onChange(of: workspace.selected?.text) { syncContext() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = AppleIntelligenceStatus.current()
        }
    }

    private func syncContext() {
        chat.codeFileName = workspace.selected?.name ?? ""
        chat.codeContext = workspace.selected?.text ?? ""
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
