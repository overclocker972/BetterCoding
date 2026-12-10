import SwiftUI
import Workbench
import DesignSystem

@main
struct BetterCodingApp: App {
    @ViewState private var model = AppModel()

    var body: some Scene {
        WindowGroup(id: "workbench") {
            WorkbenchView()
                .environment(model)
        }
        .defaultSize(width: 1440, height: 900)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { WorkbenchCommands(model: model) }

        // Aperçu détachable (pratique avec deux écrans).
        Window(Text(verbatim: "Aperçu — BetterCoding"), id: "preview") {
            DetachedPreviewWindow()
                .environment(model)
        }
        .defaultSize(width: 1000, height: 760)
        .windowToolbarStyle(.unified(showsTitle: false))

        Settings {
            SettingsRootView()
                .environment(model)
        }
    }
}
