public import Foundation

/// Élément de l'arborescence d'un projet (fichier ou dossier).
public struct ProjectItem: Identifiable, Hashable, Sendable {
    public let url: URL
    public let isDirectory: Bool
    public var id: URL { url }
    public var name: String { url.lastPathComponent }

    public init(url: URL, isDirectory: Bool) {
        self.url = url.standardizedFileURL
        self.isDirectory = isDirectory
    }
}

/// Lecture et manipulation des fichiers d'un projet, sans état.
public enum ProjectFiles {
    /// Dossiers ignorés par l'explorateur (outils, caches, dépendances).
    public static let ignoredNames: Set<String> = [
        ".git", ".svn", ".hg", ".DS_Store", ".build", ".swiftpm", "__pycache__", ".pytest_cache",
        ".mypy_cache", ".ruff_cache", "node_modules", ".venv", "venv", ".idea", ".vscode",
    ]

    /// Tous les fichiers du projet (chemins relatifs à la racine), pour l'ouverture rapide.
    /// Mêmes règles que l'explorateur ; s'arrête à `limit` fichiers pour les très gros dossiers.
    public static func allFiles(in root: URL, limit: Int = 20_000) -> [String] {
        var result: [String] = []
        var pending: [(url: URL, prefix: String)] = [(root, "")]
        while let (directory, prefix) = pending.popLast(), result.count < limit {
            for item in children(of: directory) {
                let path = prefix + item.name
                if item.isDirectory {
                    pending.append((item.url, path + "/"))
                } else {
                    result.append(path)
                    if result.count >= limit { break }
                }
            }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Taille au-delà de laquelle un fichier n'est pas ouvert dans l'éditeur.
    public static let maxEditableSize = 5 * 1024 * 1024

    /// Contenu direct d'un dossier : dossiers d'abord, puis fichiers, par ordre naturel.
    /// Les fichiers cachés (sauf quelques-uns utiles) et les dossiers ignorés sont omis.
    public static func children(of directory: URL) -> [ProjectItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: []
        ) else { return [] }
        let visibleDotFiles: Set<String> = [".gitignore", ".env", ".editorconfig"]
        let items = urls.compactMap { url -> ProjectItem? in
            let name = url.lastPathComponent
            if ignoredNames.contains(name) { return nil }
            if name.hasPrefix("."), !visibleDotFiles.contains(name) { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            return ProjectItem(url: url, isDirectory: isDirectory)
        }
        return sorted(items)
    }

    /// Tri de l'explorateur : dossiers d'abord, puis ordre « naturel » (fichier2 avant fichier10).
    public static func sorted(_ items: [ProjectItem]) -> [ProjectItem] {
        items.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Erreurs de manipulation de fichiers, avec un message lisible.
    public enum FileError: Error, Equatable {
        case invalidName
        case alreadyExists(String)
        case tooLarge
        case notText
    }

    /// Vérifie un nom saisi par l'utilisateur (pas vide, pas de « / », pas « . » ni « .. »).
    public static func validate(name: String) throws(FileError) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "." || trimmed == ".." || trimmed.contains("/") || trimmed.contains(":") {
            throw .invalidName
        }
        return trimmed
    }

    /// Crée un fichier vide (ou un dossier) dans `directory`. Renvoie son URL.
    public static func create(name: String, in directory: URL, isDirectory: Bool) throws -> URL {
        let valid = try validate(name: name)
        let url = directory.appending(path: valid, directoryHint: isDirectory ? .isDirectory : .notDirectory)
        if FileManager.default.fileExists(atPath: url.path) { throw FileError.alreadyExists(valid) }
        if isDirectory {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } else {
            try Data().write(to: url, options: .withoutOverwriting)
        }
        return url.standardizedFileURL
    }

    /// Renomme un fichier ou un dossier. Renvoie la nouvelle URL.
    public static func rename(_ url: URL, to name: String) throws -> URL {
        let valid = try validate(name: name)
        let target = url.deletingLastPathComponent().appending(path: valid).standardizedFileURL
        if target == url.standardizedFileURL { return target }
        // Changement de casse seule : autorisé même si le système de fichiers l'ignore.
        let caseOnly = target.path.lowercased() == url.standardizedFileURL.path.lowercased()
        if !caseOnly, FileManager.default.fileExists(atPath: target.path) { throw FileError.alreadyExists(valid) }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Lit un fichier texte (UTF-8, ou Latin-1 en secours). Refuse les fichiers binaires ou trop gros.
    public static func readText(at url: URL) throws -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > maxEditableSize { throw FileError.tooLarge }
        let data = try Data(contentsOf: url)
        if data.prefix(8000).contains(0) { throw FileError.notText }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        throw FileError.notText
    }

    /// `true` si `url` est `ancestor` ou se trouve à l'intérieur.
    public static func isInside(_ url: URL, _ ancestor: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let base = ancestor.standardizedFileURL.path
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }
}
