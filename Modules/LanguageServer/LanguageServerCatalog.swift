public import Foundation

/// Commande qui lance un serveur de langage.
public struct LanguageServerCommand: Sendable, Hashable {
    /// Identifiant stable (« sourcekit-lsp », « jedi »…), utilisé pour regrouper les fichiers.
    public var id: String
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]

    public init(id: String, executable: URL, arguments: [String] = [], environment: [String: String] = [:]) {
        self.id = id
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
    }
}

/// Choisit le serveur de langage selon l'extension du fichier.
public struct LanguageServerCatalog: Sendable {
    /// Python embarqué (avec jedi-language-server installé), s'il existe.
    public var python: URL?
    /// Dossiers où chercher les exécutables (en plus du PATH).
    public var searchPaths: [String]

    public init(python: URL?, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.python = python
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        paths += ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", "/usr/bin"]
        var seen = Set<String>()
        self.searchPaths = paths.filter { seen.insert($0).inserted }
    }

    /// Identifiant de langage LSP pour une extension (nil = non pris en charge).
    public static func languageID(forExtension ext: String) -> String? {
        switch ext.lowercased() {
        case "swift": "swift"
        case "py", "pyw": "python"
        case "c", "h": "c"
        case "cpp", "cc", "cxx", "hpp", "hh", "hxx": "cpp"
        case "m": "objective-c"
        case "mm": "objective-cpp"
        case "js", "mjs", "cjs": "javascript"
        case "jsx": "javascriptreact"
        case "ts", "mts", "cts": "typescript"
        case "tsx": "typescriptreact"
        default: nil
        }
    }

    /// Commande du serveur pour ce langage (nil si aucun n'est installé).
    public func command(forLanguage languageID: String) -> LanguageServerCommand? {
        switch languageID {
        case "swift", "c", "cpp", "objective-c", "objective-cpp":
            return sourceKit()
        case "python":
            return pythonServer()
        case "javascript", "javascriptreact", "typescript", "typescriptreact":
            return find("typescript-language-server").map {
                LanguageServerCommand(id: "typescript", executable: $0, arguments: ["--stdio"], environment: pathEnvironment)
            }
        default:
            return nil
        }
    }

    func sourceKit() -> LanguageServerCommand? {
        var candidates: [String] = []
        if let resolved = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link") {
            candidates.append(resolved + "/usr/bin/sourcekit-lsp")
            candidates.append(resolved + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/sourcekit-lsp")
        }
        candidates += [
            "/Library/Developer/CommandLineTools/usr/bin/sourcekit-lsp",
            "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/sourcekit-lsp",
            "/usr/bin/sourcekit-lsp",
        ]
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return LanguageServerCommand(id: "sourcekit-lsp", executable: URL(fileURLWithPath: path))
    }

    func pythonServer() -> LanguageServerCommand? {
        if let python, Self.hasModule("jedi_language_server", python: python) {
            return LanguageServerCommand(id: "jedi", executable: python, arguments: [
                "-c", "import sys; from jedi_language_server.cli import cli; sys.argv[0] = 'jedi-language-server'; sys.exit(cli())",
            ])
        }
        if let pyright = find("pyright-langserver") {
            return LanguageServerCommand(id: "pyright", executable: pyright, arguments: ["--stdio"], environment: pathEnvironment)
        }
        if let pylsp = find("pylsp") {
            return LanguageServerCommand(id: "pylsp", executable: pylsp)
        }
        if let jedi = find("jedi-language-server") {
            return LanguageServerCommand(id: "jedi", executable: jedi)
        }
        return nil
    }

    /// Vrai si le module Python est présent dans site-packages (sans lancer Python).
    static func hasModule(_ module: String, python: URL) -> Bool {
        let lib = python.deletingLastPathComponent().deletingLastPathComponent().appending(path: "lib")
        guard let versions = try? FileManager.default.contentsOfDirectory(atPath: lib.path) else { return false }
        return versions.contains { version in
            version.hasPrefix("python")
                && FileManager.default.fileExists(atPath: lib.appending(path: "\(version)/site-packages/\(module)").path)
        }
    }

    func find(_ name: String) -> URL? {
        searchPaths
            .map { $0 + "/" + name }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// PATH complet pour les serveurs écrits en Node (qui lancent `node` par son nom).
    var pathEnvironment: [String: String] { ["PATH": searchPaths.joined(separator: ":")] }
}
