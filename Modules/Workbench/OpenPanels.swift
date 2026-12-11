import AppKit
import UniformTypeIdentifiers

/// Fenêtres « Ouvrir » du système.
@MainActor
enum OpenPanels {
    /// ⌘O : fichiers et dossiers. Un dossier devient le projet ; les fichiers s'ouvrent en onglets.
    static func openAnything(in workspace: WorkspaceSession, then refresh: () -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = L("open.panel.message")
        panel.prompt = L("open.panel.prompt")
        panel.directoryURL = workspace.projectRoot
        guard panel.runModal() == .OK else { return }
        open(panel.urls, in: workspace)
        refresh()
    }

    /// Choisir un dossier de projet.
    static func openFolder(in workspace: WorkspaceSession) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = L("open.folder.message")
        panel.prompt = L("open.panel.prompt")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        workspace.openProject(url)
    }

    static func open(_ urls: [URL], in workspace: WorkspaceSession) {
        for url in urls {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            if isDirectory && !isPackage {
                workspace.openProject(url)
            } else {
                openFile(url, in: workspace)
            }
        }
    }

    /// Ouvre un fichier dans l'éditeur ; les images, PDF, etc. partent dans l'app par défaut.
    static func openFile(_ url: URL, in workspace: WorkspaceSession) {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? nil
        if let type, type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .audiovisualContent)
            || type.conforms(to: .archive) || type.conforms(to: .application) {
            NSWorkspace.shared.open(url)
            return
        }
        workspace.open(url)
    }
}
