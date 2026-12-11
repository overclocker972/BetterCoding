public import SwiftUI
public import SettingsStore
public import LivePreview
public import TerminalKit
import DesignSystem
import SystemMonitor
import AIEngine
import AppKit

/// Racine de l'état de l'app : créée une fois, partagée par toutes les fenêtres.
@MainActor
public final class AppModel {
    public let settings: AppSettings
    public let layout: LayoutStore
    public let workspace: WorkspaceSession
    public let preview: PreviewSession
    public let terminals: TerminalSessions
    let live: LiveCoordinator
    let monitor: MonitorModel
    /// Conversation avec l'IA : une seule, partagée par le panneau et les menus de l'éditeur.
    let ai: AIChatModel
    /// Modèles locaux (téléchargements, choix du moteur d'IA).
    let models: LocalModelsModel

    public init() {
        settings = AppSettings()
        layout = LayoutStore()
        workspace = WorkspaceSession()
        preview = PreviewSession()
        terminals = TerminalSessions()
        live = LiveCoordinator(settings: settings, workspace: workspace, preview: preview)
        monitor = MonitorModel(settings: settings)
        ai = AIChatModel()
        models = LocalModelsModel(settings: settings, chat: ai)

        // Aperçu → code : un clic sur un élément place le curseur sur sa ligne.
        preview.onSelectLine = { [workspace] line in workspace.reveal(line: line) }

        monitor.start()

        // Rien ne se perd en quittant : les frappes pas encore enregistrées partent tout de suite.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [workspace, live] _ in
            MainActor.assumeIsolated {
                workspace.saveAll()
                live.stopDevServer()
                live.stopWebApp()
            }
        }
    }
}

public extension View {
    /// Injecte tout l'état de l'app dans l'environnement SwiftUI.
    func environment(_ model: AppModel) -> some View {
        self
            .environment(model.settings)
            .environment(model.layout)
            .environment(model.workspace)
            .environment(model.preview)
            .environment(model.terminals)
            .environment(model.live)
            .environment(model.monitor)
            .environment(model.ai)
            .environment(model.models)
            .environment(\.glassEnabled, model.settings.values.glassEnabled)
    }
}
