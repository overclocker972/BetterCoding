public import Foundation

/// Dossier où l'app garde sa propre copie des images et vidéos de fond.
///
/// Sans copie, déplacer ou supprimer le fichier d'origine ferait disparaître le fond.
/// Une image déjà importée (même contenu, même nom) n'est pas copiée deux fois.
public struct WallpaperLibrary: Sendable {
    public let directory: URL

    /// `~/Library/Application Support/BetterCoding/Wallpapers`.
    public static let shared = WallpaperLibrary(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/Wallpapers", directoryHint: .isDirectory)
    )

    public init(directory: URL) {
        self.directory = directory.standardizedFileURL
    }

    /// Vrai si le fichier est une copie gardée par l'app.
    public func contains(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        let parent = URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent()
        return parent.path == directory.path
    }

    /// Copie le fichier dans la bibliothèque et renvoie le chemin de la copie.
    /// Un fichier déjà dans la bibliothèque est renvoyé tel quel.
    public func importFile(at source: URL) throws -> String {
        let source = source.standardizedFileURL
        if contains(source.path) { return source.path }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var index = 1
        while true {
            let name = index == 1 ? base : "\(base) \(index)"
            let target = directory.appending(path: ext.isEmpty ? name : "\(name).\(ext)")
            if !fileManager.fileExists(atPath: target.path) {
                try fileManager.copyItem(at: source, to: target)
                return target.path
            }
            if fileManager.contentsEqual(atPath: source.path, andPath: target.path) {
                return target.path
            }
            index += 1
        }
    }

    /// Supprime les copies que plus rien n'utilise (sorties des récents ou retirées).
    /// Renvoie les chemins supprimés.
    @discardableResult
    public func prune(keeping paths: [String]) -> [String] {
        let fileManager = FileManager.default
        let kept = Set(paths.filter(contains).map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                               options: [.skipsHiddenFiles]) else { return [] }
        var removed: [String] = []
        for file in files {
            let path = file.standardizedFileURL.path
            guard !kept.contains(path) else { continue }
            if (try? fileManager.removeItem(at: file)) != nil { removed.append(path) }
        }
        return removed
    }
}

extension SettingsValues {
    /// Tous les fichiers de fond encore utilisés : les récents et le fond affiché.
    public var wallpaperFilesInUse: [String] {
        switch wallpaperKind {
        case .gradient: recentWallpapers
        case .image: recentWallpapers + [wallpaperImagePath]
        case .video: recentWallpapers + [wallpaperVideoPath]
        }
    }
}
