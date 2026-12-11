import SwiftUI
import SettingsStore
import AIEngine

// MARK: - « Corriger avec l'IA » et leçons sur une erreur

extension AIChatModel {
    /// Demande à l'IA de corriger `error` dans le fichier actif.
    /// La réponse arrive sous forme de proposition (Appliquer / Refuser).
    func requestFix(of error: String, workspace: WorkspaceSession, settings: AppSettings) {
        request(.fixError, error: error, workspace: workspace, settings: settings,
                promptKey: "ai.fix.prompt", displayKey: "ai.fix.display")
    }

    /// Demande une courte leçon, adaptée au niveau, pour comprendre `error`.
    func requestErrorLesson(for error: String, workspace: WorkspaceSession, settings: AppSettings) {
        request(.lesson, error: error, workspace: workspace, settings: settings,
                promptKey: "ai.lesson.error.prompt", displayKey: "ai.lesson.error.display")
    }

    private func request(_ task: AITask, error: String, workspace: WorkspaceSession, settings: AppSettings,
                         promptKey: String, displayKey: String) {
        guard !isGenerating, isAvailable else { return }
        syncContext(workspace: workspace, settings: settings)
        errorOutput = error
        Task { await ask(task, question: L(dynamic: promptKey), display: L(dynamic: displayKey)) }
    }
}

/// Boutons « Corriger avec l'IA » et « Comprendre l'erreur ».
struct AIErrorButtons: View {
    let error: String
    @Environment(AIChatModel.self) private var chat
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 8) {
            Button {
                chat.requestFix(of: error, workspace: workspace, settings: settings)
            } label: {
                Label { Text(l: "ai.fix.button") } icon: { Image(systemName: "sparkles") }
            }
            .buttonStyle(.borderedProminent)
            Button {
                chat.requestErrorLesson(for: error, workspace: workspace, settings: settings)
            } label: {
                Label { Text(l: "ai.lesson.error.button") } icon: { Image(systemName: "graduationcap") }
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.small)
        .disabled(chat.isGenerating || !chat.isAvailable || workspace.selected == nil)
    }
}
