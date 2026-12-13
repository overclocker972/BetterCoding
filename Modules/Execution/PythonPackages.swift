public import Foundation
import Synchronization

/// Environnement virtuel (`.venv`) trouvé dans un projet.
public struct VirtualEnvironment: Sendable, Hashable {
    /// Dossier du venv (ex. `projet/.venv`).
    public let root: URL
    /// Interpréteur du venv (`bin/python`).
    public let python: URL
    /// Dossier `lib/pythonX.Y/site-packages`.
    public let sitePackages: URL
}

/// Paquet installé (nom et version, d'après `pip list`).
public struct InstalledPackage: Sendable, Hashable, Identifiable, Decodable {
    public let name: String
    public let version: String
    public var id: String { name.lowercased() }

    public init(name: String, version: String) {
        self.name = name
        self.version = version
    }
}

/// Paquets Python ajoutés par l'utilisateur, avec pip.
///
/// Deux endroits possibles :
/// - « tous les projets » : un dossier `site-packages` propre à l'app (Application Support),
///   rangé par version de Python pour ne jamais mélanger des modules compilés ;
/// - le `.venv` du projet, s'il existe et a la même version de Python que l'interpréteur.
///
/// Ces dossiers sont ajoutés **à la fin** de `sys.path` : les paquets fournis avec l'app
/// (numpy, matplotlib…) restent prioritaires. Le réseau ne sert que lorsque l'utilisateur
/// demande lui-même une installation.
public struct PythonPackages: Sendable {
    /// Où installer ou supprimer.
    public enum Target: Sendable, Hashable {
        case user
        case environment(VirtualEnvironment)
    }

    public enum Failure: LocalizedError, Equatable {
        case invalidName(String)
        case notInstalledHere(String)
        case commandFailed(code: Int32, log: String)

        public var errorDescription: String? {
            switch self {
            case .invalidName(let name):
                String(localized: "Nom de paquet invalide : \(name)", bundle: .module)
            case .notInstalledHere(let name):
                String(localized: "« \(name) » n'est pas installé à cet endroit.", bundle: .module)
            case .commandFailed(let code, let log):
                String(localized: "pip a échoué (code \(code)).", bundle: .module) + (log.isEmpty ? "" : "\n" + log)
            }
        }
    }

    static func failed(_ error: any Error) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { $0.finish(throwing: error) }
    }

    public let interpreter: URL
    /// Version courte de l'interpréteur (ex. `3.13`).
    public let version: String
    /// Dossier des paquets « tous les projets ».
    public let userSitePackages: URL

    public init(interpreter: URL, version: String, root: URL? = nil) {
        self.interpreter = interpreter
        self.version = version
        let base = root ?? Self.defaultRoot
        userSitePackages = base.appending(path: version, directoryHint: .isDirectory)
            .appending(path: "site-packages", directoryHint: .isDirectory)
    }

    /// Prépare le gestionnaire pour cet interpréteur (lit sa version : un court lancement).
    public static func load(interpreter: URL, root: URL? = nil) -> PythonPackages? {
        guard let version = version(of: interpreter) else { return nil }
        return PythonPackages(interpreter: interpreter, version: version, root: root)
    }

    static var defaultRoot: URL {
        URL.applicationSupportDirectory
            .appending(path: "BetterCoding", directoryHint: .isDirectory)
            .appending(path: "Python", directoryHint: .isDirectory)
    }

    // MARK: - Chemins

    /// Le `.venv` (ou `venv`, `env`) du projet, s'il a la même version de Python.
    public func projectEnvironment(in project: URL?) -> VirtualEnvironment? {
        guard let project else { return nil }
        for name in [".venv", "venv", "env"] {
            let root = project.appending(path: name, directoryHint: .isDirectory)
            guard let environment = Self.environment(at: root), environmentVersion(root) == version else { continue }
            return environment
        }
        return nil
    }

    /// Dossiers à ajouter à `sys.path` : le venv du projet, puis les paquets « tous les projets ».
    public func searchPaths(project: URL?) -> [URL] {
        var paths: [URL] = []
        if let environment = projectEnvironment(in: project) { paths.append(environment.sitePackages) }
        if FileManager.default.fileExists(atPath: userSitePackages.path) { paths.append(userSitePackages) }
        return paths
    }

    /// Lit un venv : son interpréteur et son `site-packages`.
    static func environment(at root: URL) -> VirtualEnvironment? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.appending(path: "pyvenv.cfg").path) else { return nil }
        let lib = root.appending(path: "lib", directoryHint: .isDirectory)
        guard let folder = (try? manager.contentsOfDirectory(atPath: lib.path))?
            .filter({ $0.hasPrefix("python3") }).sorted().last else { return nil }
        let sitePackages = lib.appending(path: folder, directoryHint: .isDirectory)
            .appending(path: "site-packages", directoryHint: .isDirectory)
        guard manager.fileExists(atPath: sitePackages.path) else { return nil }
        let bin = root.appending(path: "bin", directoryHint: .isDirectory)
        let python = ["python3", "python"].map { bin.appending(path: $0) }
            .first { manager.isExecutableFile(atPath: $0.path) } ?? bin.appending(path: "python3")
        return VirtualEnvironment(root: root, python: python, sitePackages: sitePackages)
    }

    /// Version `X.Y` d'un venv, d'après `pyvenv.cfg` (sinon d'après `lib/pythonX.Y`).
    func environmentVersion(_ root: URL) -> String? {
        if let text = try? String(contentsOf: root.appending(path: "pyvenv.cfg"), encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, parts[0] == "version" || parts[0] == "version_info" else { continue }
                let numbers = parts[1].split(separator: ".")
                if numbers.count >= 2 { return "\(numbers[0]).\(numbers[1])" }
            }
        }
        return Self.environment(at: root).map { $0.sitePackages.deletingLastPathComponent().lastPathComponent }
            .map { String($0.dropFirst("python".count)) }
    }

    // MARK: - Actions

    /// Installe des paquets (ex. `requests`, `rich==13.7`). Renvoie le journal de pip, ligne par ligne.
    public func install(_ specs: [String], into target: Target) -> AsyncThrowingStream<String, any Error> {
        if let invalid = specs.first(where: { !Self.isValidSpec($0) }) {
            return Self.failed( Failure.invalidName(invalid))
        }
        let common = ["install", "--upgrade", "--disable-pip-version-check", "--no-input",
                      "--progress-bar", "off", "--no-warn-script-location"]
        switch target {
        case .user:
            do {
                try FileManager.default.createDirectory(at: userSitePackages, withIntermediateDirectories: true)
            } catch {
                return Self.failed( error)
            }
            return Self.run(interpreter, ["-I", "-m", "pip"] + common + ["--target", userSitePackages.path] + specs)
        case .environment(let environment):
            return Self.run(environment.python, ["-m", "pip"] + common + specs)
        }
    }

    /// Supprime un paquet. Pour « tous les projets », seulement s'il est bien dans ce dossier :
    /// les paquets fournis avec l'app ne sont jamais touchés.
    public func uninstall(_ name: String, from target: Target) -> AsyncThrowingStream<String, any Error> {
        guard Self.isValidName(name) else { return Self.failed( Failure.invalidName(name)) }
        switch target {
        case .user:
            let folder = userSitePackages
            let installed = (try? Self.installedNames(in: folder)) ?? []
            guard installed.contains(Self.normalized(name)) else {
                return Self.failed( Failure.notInstalledHere(name))
            }
            // Sans -I : PYTHONPATH place le dossier en tête, et pip supprime cette copie-là.
            return Self.run(interpreter, ["-s", "-m", "pip", "uninstall", "-y", "--disable-pip-version-check", name],
                            environment: ["PYTHONPATH": folder.path, "PYTHONNOUSERSITE": "1"])
        case .environment(let environment):
            return Self.run(environment.python, ["-m", "pip", "uninstall", "-y", "--disable-pip-version-check", name])
        }
    }

    /// Paquets installés à cet endroit.
    public func list(_ target: Target) async throws -> [InstalledPackage] {
        let output: String
        switch target {
        case .user:
            guard FileManager.default.fileExists(atPath: userSitePackages.path) else { return [] }
            output = try await Self.capture(interpreter, ["-I", "-m", "pip", "list", "--format=json",
                                                          "--disable-pip-version-check", "--path", userSitePackages.path])
        case .environment(let environment):
            output = try await Self.capture(environment.python, ["-m", "pip", "list", "--format=json",
                                                                 "--disable-pip-version-check"])
        }
        // pip peut écrire un avertissement avant le JSON : ne garder que le tableau.
        guard let start = output.firstIndex(of: "["), let end = output.lastIndex(of: "]") else { return [] }
        let packages = try JSONDecoder().decode([InstalledPackage].self, from: Data(output[start...end].utf8))
        return packages.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// Crée `projet/.venv` avec l'interpréteur de l'app (pip compris).
    public func createEnvironment(in project: URL) -> AsyncThrowingStream<String, any Error> {
        Self.run(interpreter, ["-I", "-m", "venv", project.appending(path: ".venv", directoryHint: .isDirectory).path])
    }

    // MARK: - Module manquant

    /// Nom du module dans « No module named 'cv2' » (le premier niveau seulement).
    public static func missingModule(in message: String) -> String? {
        guard let range = message.range(of: "No module named ") else { return nil }
        let rest = message[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
        let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
        guard let top = name.split(separator: ".").first, !top.isEmpty else { return nil }
        return String(top)
    }

    /// Paquet pip qui fournit un module (souvent le même nom).
    public static func suggestedPackage(forModule module: String) -> String {
        let known = [
            "cv2": "opencv-python", "PIL": "pillow", "sklearn": "scikit-learn", "yaml": "pyyaml",
            "bs4": "beautifulsoup4", "dateutil": "python-dateutil", "dotenv": "python-dotenv",
            "Crypto": "pycryptodome", "serial": "pyserial", "usb": "pyusb", "skimage": "scikit-image",
            "attr": "attrs", "jwt": "PyJWT", "magic": "python-magic", "docx": "python-docx",
            "pptx": "python-pptx", "telegram": "python-telegram-bot", "discord": "discord.py",
            "OpenGL": "PyOpenGL", "wx": "wxPython", "gi": "PyGObject", "fitz": "PyMuPDF",
        ]
        return known[module] ?? module
    }

    // MARK: - Noms

    /// Nom de paquet, avec éventuellement des extras et une version (`rich[jupyter]>=13`).
    static func isValidSpec(_ spec: String) -> Bool {
        guard let first = spec.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-[],<>=!~"))
        return spec.count <= 200 && spec.unicodeScalars.allSatisfy { allowed.contains($0) && $0.isASCII }
    }

    static func isValidName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return name.count <= 200 && name.unicodeScalars.allSatisfy { allowed.contains($0) && $0.isASCII }
    }

    /// Découpe la saisie de l'utilisateur (« requests rich, flask ») en noms.
    public static func specs(from text: String) -> [String] {
        text.split { $0 == " " || $0 == "," || $0.isNewline || $0 == "\t" }.map(String.init)
    }

    /// Nom normalisé selon PEP 503 (`Foo_Bar` → `foo-bar`).
    static func normalized(_ name: String) -> String {
        name.lowercased().replacing(/[-_.]+/, with: "-")
    }

    /// Noms (normalisés) des paquets d'un dossier `--target`, d'après les `*.dist-info`.
    static func installedNames(in folder: URL) throws -> Set<String> {
        let entries = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return Set(entries.compactMap { entry -> String? in
            guard entry.hasSuffix(".dist-info") else { return nil }
            let stem = entry.dropLast(".dist-info".count)
            // « nom-version » : le nom s'arrête au dernier tiret.
            guard let dash = stem.lastIndex(of: "-") else { return normalized(String(stem)) }
            return normalized(String(stem[..<dash]))
        })
    }

    // MARK: - Processus

    /// Version `X.Y` d'un interpréteur (mise en cache).
    static func version(of interpreter: URL) -> String? {
        if let cached = versions.withLock({ $0[interpreter.path] }) { return cached }
        let process = Process()
        process.executableURL = interpreter
        process.arguments = ["-I", "-c", "import sys; print('%d.%d' % sys.version_info[:2])"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, text.wholeMatch(of: /\d+\.\d+/) != nil else { return nil }
        versions.withLock { $0[interpreter.path] = text }
        return text
    }

    private static let versions = Mutex<[String: String]>([:])

    /// Lance une commande et renvoie sa sortie (stdout + stderr) ligne par ligne.
    /// Une sortie en erreur termine le flux avec `Failure.commandFailed` ; l'annulation arrête le processus.
    static func run(_ executable: URL, _ arguments: [String],
                    environment extra: [String: String] = [:],
                    directory: URL? = nil) -> AsyncThrowingStream<String, any Error> {
        let (stream, continuation) = AsyncThrowingStream<String, any Error>.makeStream()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        for key in ["PYTHONPATH", "PYTHONHOME", "PYTHONSTARTUP", "PIP_TARGET", "PIP_PREFIX", "VIRTUAL_ENV"] {
            environment[key] = nil
        }
        environment["PYTHONUNBUFFERED"] = "1"
        environment["PIP_NO_CACHE_DIR"] = "1"
        environment.merge(extra) { $1 }
        process.environment = environment
        if let directory { process.currentDirectoryURL = directory }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let log = OutputLines()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            for line in log.append(handle.availableData) { continuation.yield(line) }
        }
        process.terminationHandler = { process in
            pipe.fileHandleForReading.readabilityHandler = nil
            for line in log.append(pipe.fileHandleForReading.readDataToEndOfFile()) + log.flush() {
                continuation.yield(line)
            }
            if process.terminationReason == .exit, process.terminationStatus == 0 {
                continuation.finish()
            } else if process.terminationReason == .uncaughtSignal {
                continuation.finish(throwing: CancellationError())
            } else {
                continuation.finish(throwing: Failure.commandFailed(code: process.terminationStatus, log: log.tail))
            }
        }
        continuation.onTermination = { termination in
            if case .cancelled = termination, process.isRunning { process.terminate() }
        }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            continuation.finish(throwing: error)
        }
        return stream
    }

    /// Lance une commande et renvoie toute sa sortie.
    static func capture(_ executable: URL, _ arguments: [String]) async throws -> String {
        var lines: [String] = []
        for try await line in run(executable, arguments) { lines.append(line) }
        return lines.joined(separator: "\n")
    }
}

/// Découpe une sortie en lignes au fil de l'eau, et garde les dernières pour expliquer une erreur.
final class OutputLines: Sendable {
    private struct State {
        var pending = Data()
        var recent: [String] = []
    }

    private let state = Mutex(State())

    /// Ajoute des octets et renvoie les lignes complètes.
    func append(_ data: Data) -> [String] {
        state.withLock { state in
            state.pending.append(data)
            var complete: [String] = []
            while let newline = state.pending.firstIndex(of: 0x0A) {
                complete.append(String(decoding: state.pending[state.pending.startIndex..<newline], as: UTF8.self))
                state.pending.removeSubrange(state.pending.startIndex...newline)
            }
            Self.keep(complete, in: &state)
            return complete
        }
    }

    /// Renvoie la dernière ligne, si elle n'a pas de retour à la ligne.
    func flush() -> [String] {
        state.withLock { state in
            guard !state.pending.isEmpty else { return [] }
            let line = String(decoding: state.pending, as: UTF8.self)
            state.pending.removeAll()
            Self.keep([line], in: &state)
            return [line]
        }
    }

    /// Les dernières lignes.
    var tail: String { state.withLock { $0.recent.joined(separator: "\n") } }

    private static func keep(_ lines: [String], in state: inout State) {
        state.recent.append(contentsOf: lines)
        if state.recent.count > 20 { state.recent.removeFirst(state.recent.count - 20) }
    }
}
