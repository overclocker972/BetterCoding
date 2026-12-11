public import Foundation

/// Accès en **lecture seule** aux fichiers d'un projet, sans jamais en sortir.
///
/// Utilisé par les outils de l'IA : un chemin qui remonte (`..`), un chemin absolu
/// hors du projet ou un lien symbolique qui pointe ailleurs est refusé.
public struct ProjectSandbox: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case outsideProject(String)
        case notFound(String)
        case notText(String)
    }

    /// Dossiers ignorés quand on liste (lourds ou sans intérêt pour l'IA).
    public static let ignoredNames: Set<String> = [
        ".git", ".build", "build", "node_modules", "__pycache__", ".venv", "venv",
        ".DS_Store", ".swiftpm", "DerivedData", ".mypy_cache", ".pytest_cache",
    ]

    public let root: URL
    /// Taille maximale lue dans un fichier, en octets.
    public var maxReadBytes: Int
    /// Nombre maximal d'éléments renvoyés par `list`.
    public var maxListedItems: Int

    public init(root: URL, maxReadBytes: Int = 12_000, maxListedItems: Int = 200) {
        self.root = Self.canonical(root)
        self.maxReadBytes = maxReadBytes
        self.maxListedItems = maxListedItems
    }

    private static func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Transforme un chemin donné par l'IA en URL sûre, à l'intérieur du projet.
    public func resolve(_ path: String) throws -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: URL
        if trimmed.isEmpty || trimmed == "." || trimmed == "/" {
            candidate = root
        } else if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            candidate = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        } else {
            candidate = root.appending(path: trimmed)
        }
        let resolved = Self.canonical(candidate)
        let rootPath = root.path(percentEncoded: false)
        let resolvedPath = resolved.path(percentEncoded: false)
        let base = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard resolvedPath == rootPath || resolvedPath + "/" == base || resolvedPath.hasPrefix(base) else {
            throw Failure.outsideProject(path)
        }
        return resolved
    }

    /// Chemin relatif à la racine, pour l'affichage.
    public func relativePath(of url: URL) -> String {
        let rootPath = root.path(percentEncoded: false)
        let path = Self.canonical(url).path(percentEncoded: false)
        guard path.hasPrefix(rootPath) else { return path }
        return String(path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Lit un fichier texte du projet (tronqué à `maxReadBytes`).
    public func readText(_ path: String) throws -> String {
        let url = try resolve(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw Failure.notFound(path)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxReadBytes + 1) ?? Data()
        let truncated = data.count > maxReadBytes
        let slice = data.prefix(maxReadBytes)
        guard !slice.contains(0) else { throw Failure.notText(path) }
        // Une coupure au milieu d'un caractère UTF-8 : on recule jusqu'à un texte valide.
        var text: String?
        var end = slice.count
        while text == nil, end > max(0, slice.count - 4) {
            text = String(data: slice.prefix(end), encoding: .utf8)
            end -= 1
        }
        guard let text else { throw Failure.notText(path) }
        return truncated ? text + "\n[…]" : text
    }

    /// Liste un dossier du projet (dossiers suivis de `/`), triés, sans les dossiers ignorés.
    public func list(_ path: String) throws -> [String] {
        let url = try resolve(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw Failure.notFound(path)
        }
        let items = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        let names = items
            .filter { !Self.ignoredNames.contains($0.lastPathComponent) }
            .map { item -> String in
                let directory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                return item.lastPathComponent + (directory ? "/" : "")
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return Array(names.prefix(maxListedItems))
    }
}
