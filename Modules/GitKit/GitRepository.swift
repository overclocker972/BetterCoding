public import Foundation

/// Erreur renvoyée par une commande Git.
public enum GitError: Error, Sendable, Equatable, LocalizedError {
    /// Aucun Git trouvé sur ce Mac (outils de ligne de commande absents).
    case gitNotFound
    /// La commande a échoué : message de Git (en anglais, tel quel).
    case failed(command: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .gitNotFound: "git introuvable"
        case let .failed(_, message): message
        }
    }
}

/// Lance l'exécutable `git` dans un processus séparé.
public enum GitCommand {
    /// Emplacements essayés dans l'ordre. `/usr/bin/git` vient en dernier : sans les outils
    /// de ligne de commande, il ouvre une fenêtre d'installation au lieu de répondre.
    static let candidates = [
        "/opt/homebrew/bin/git",
        "/usr/local/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
    ]

    /// Exécutable Git à utiliser (nil = aucun).
    public static let executable: URL? = {
        let manager = FileManager.default
        if let path = candidates.first(where: { manager.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: path)
        }
        // Outils choisis avec xcode-select (autre emplacement d'Xcode…).
        if let resolved = try? manager.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"),
           manager.isExecutableFile(atPath: resolved + "/usr/bin/git") {
            return URL(fileURLWithPath: resolved + "/usr/bin/git")
        }
        return nil
    }()

    public struct Output: Sendable {
        public var status: Int32
        public var stdout: Data
        public var stderr: String
        public var text: String { String(decoding: stdout, as: UTF8.self) }
    }

    /// Exécute `git <arguments>` dans `directory`, hors du fil principal.
    public static func run(_ arguments: [String], in directory: URL, input: Data? = nil) async throws -> Output {
        guard let executable else { throw GitError.gitNotFound }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                process.currentDirectoryURL = directory
                var environment = ProcessInfo.processInfo.environment
                environment["GIT_OPTIONAL_LOCKS"] = "0"   // `status` ne bloque pas un autre Git
                environment["GIT_TERMINAL_PROMPT"] = "0"  // jamais de question dans le vide
                environment["GIT_PAGER"] = "cat"
                environment["LC_ALL"] = "C"
                process.environment = environment
                let out = Pipe(), err = Pipe(), inPipe = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = input == nil ? FileHandle.nullDevice : inPipe
                let errors = DataBox()
                err.fileHandleForReading.readabilityHandler = { handle in errors.append(handle.availableData) }
                do {
                    try process.run()
                } catch {
                    err.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                    return
                }
                if let input {
                    inPipe.fileHandleForWriting.write(input)
                    try? inPipe.fileHandleForWriting.close()
                }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                err.fileHandleForReading.readabilityHandler = nil
                errors.append(err.fileHandleForReading.readDataToEndOfFile())
                continuation.resume(returning: Output(status: process.terminationStatus, stdout: data,
                                                      stderr: errors.string))
            }
        }
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ more: Data) { lock.withLock { data.append(more) } }
    var string: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}

/// Un dépôt Git (dossier de travail). Toutes les opérations sont asynchrones.
public struct GitRepository: Sendable, Hashable {
    /// Racine du dépôt (dossier qui contient `.git`).
    public let root: URL

    public init(root: URL) { self.root = root.standardizedFileURL }

    /// Dépôt qui contient ce dossier, s'il y en a un.
    public static func discover(from directory: URL) async -> GitRepository? {
        guard let output = try? await GitCommand.run(["rev-parse", "--show-toplevel"], in: directory),
              output.status == 0 else { return nil }
        let path = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        return GitRepository(root: URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath())
    }

    /// Crée un dépôt vide dans ce dossier (branche « main »).
    @discardableResult
    public static func initialize(at directory: URL) async throws -> GitRepository {
        try await checked(["init", "-q", "-b", "main"], in: directory)
        guard let repository = await discover(from: directory) else {
            throw GitError.failed(command: "init", message: "git init")
        }
        return repository
    }

    /// Statut complet (branche, fichiers modifiés).
    public func status() async throws -> GitSnapshot {
        let output = try await Self.checked(
            ["status", "--porcelain=v1", "-z", "--branch", "--untracked-files=all"], in: root)
        return GitSnapshot.parse(porcelain: output.stdout)
    }

    /// Contenu du fichier au dernier commit (nil s'il n'y existe pas).
    public func headContent(of relativePath: String) async -> String? {
        guard let output = try? await GitCommand.run(["show", "HEAD:" + relativePath], in: root),
              output.status == 0 else { return nil }
        return String(decoding: output.stdout, as: UTF8.self)
    }

    /// Ajoute les fichiers à l'index (suppressions comprises).
    public func stage(_ paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        try await Self.checked(["add", "-A", "--"] + paths, in: root)
    }

    /// Indexe toutes les modifications du dépôt.
    public func stageAll() async throws {
        try await Self.checked(["add", "-A"], in: root)
    }

    /// Retire les fichiers de l'index (les modifications restent dans les fichiers).
    public func unstage(_ paths: [String], hasCommits: Bool = true) async throws {
        guard !paths.isEmpty else { return }
        if hasCommits {
            try await Self.checked(["reset", "-q", "HEAD", "--"] + paths, in: root)
        } else {
            try await Self.checked(["rm", "-q", "-r", "--cached", "--"] + paths, in: root)
        }
    }

    /// Annule les modifications non indexées d'un fichier suivi (retour à l'index).
    public func discard(_ paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        try await Self.checked(["checkout", "-q", "--"] + paths, in: root)
    }

    /// Crée un commit avec les fichiers indexés. Renvoie le résumé de Git.
    @discardableResult
    public func commit(message: String) async throws -> String {
        let output = try await Self.checked(["commit", "-q", "-F", "-"], in: root, input: Data(message.utf8))
        return output.text
    }

    /// Branches locales, par ordre alphabétique.
    public func branches() async throws -> [String] {
        let output = try await Self.checked(["branch", "--format=%(refname:short)"], in: root)
        return output.text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Passe sur une autre branche (les modifications en cours suivent, si Git le permet).
    public func switchBranch(to name: String) async throws {
        try await Self.checked(["switch", "-q", name], in: root)
    }

    /// Crée une branche et passe dessus.
    public func createBranch(_ name: String) async throws {
        try await Self.checked(["switch", "-q", "-c", name], in: root)
    }

    /// Chemin relatif à la racine du dépôt (nil si le fichier est ailleurs).
    public func relativePath(of url: URL) -> String? {
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.hasPrefix(rootPath) else { return nil }
        return String(path.dropFirst(rootPath.count))
    }

    /// URL d'un chemin relatif.
    public func url(for relativePath: String) -> URL {
        root.appendingPathComponent(relativePath, isDirectory: false)
    }

    /// Nom de branche valide pour Git (règles simplifiées de `check-ref-format`).
    public static func isValidBranchName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("-"), !name.hasPrefix("/"), !name.hasSuffix("/"),
              !name.hasSuffix("."), !name.hasSuffix(".lock"), !name.contains(".."), !name.contains("@{"),
              !name.contains("//"), name != "@" else { return false }
        let forbidden = CharacterSet(charactersIn: " ~^:?*[\\").union(.controlCharacters)
        return name.unicodeScalars.allSatisfy { !forbidden.contains($0) }
    }

    @discardableResult
    private static func checked(_ arguments: [String], in directory: URL, input: Data? = nil) async throws -> GitCommand.Output {
        let output = try await GitCommand.run(arguments, in: directory, input: input)
        guard output.status == 0 else {
            let message = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitError.failed(command: arguments.first ?? "git",
                                  message: message.isEmpty ? fallback : message)
        }
        return output
    }
}
