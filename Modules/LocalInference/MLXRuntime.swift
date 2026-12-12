public import Foundation
import Execution

/// Moteur MLX : la bibliothèque `mlx-lm` (Apple) installée à la demande dans
/// Application Support, puis exécutée par le Python embarqué dans un processus à part.
/// MLX tire le meilleur des puces Apple (mémoire unifiée, GPU Metal).
public enum MLXRuntime {
    /// Dossier du moteur (environ 500 Mo une fois installé).
    public static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "BetterCoding/MLX", directoryHint: .isDirectory)
    }

    /// Paquets Python de MLX (`pip install --target`).
    public static var sitePackages: URL { directory.appending(path: "site-packages", directoryHint: .isDirectory) }

    /// Taille approximative du téléchargement (affichée avant l'installation).
    public static let approximateSize: Int64 = 490_000_000

    /// Vrai si `mlx-lm` est installé et utilisable.
    public static var isInstalled: Bool { isInstalled(at: sitePackages) }

    static func isInstalled(at packages: URL) -> Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: packages.appending(path: "mlx_lm/__init__.py").path)
            && manager.fileExists(atPath: packages.appending(path: "mlx").path)
    }

    /// Python utilisé pour MLX (celui embarqué dans l'app en priorité).
    static var python: URL? { PythonLocator.defaultInterpreter() }

    /// Script du processus MLX, fourni avec l'app.
    static var workerScript: URL? {
        Bundle.module.url(forResource: "mlx_worker", withExtension: "py", subdirectory: "Python")
    }

    public enum Failure: Error, Equatable, Sendable {
        /// Python introuvable.
        case noPython
        /// `pip` a échoué (code de sortie) ; les dernières lignes du journal sont fournies.
        case installFailed(code: Int32, log: String)
        /// Le moteur n'est pas installé.
        case notInstalled
        /// Le processus MLX s'est arrêté ou a renvoyé une erreur.
        case worker(String)
    }

    // MARK: - Installation

    /// Installe `mlx-lm` avec pip. Le flux donne les lignes du journal de pip ;
    /// il se termine quand le moteur est prêt. Arrêter l'écoute annule l'installation.
    public static func install() -> AsyncThrowingStream<String, any Error> {
        let (stream, continuation) = AsyncThrowingStream<String, any Error>.makeStream()
        guard let python else {
            continuation.finish(throwing: Failure.noPython)
            return stream
        }
        let manager = FileManager.default
        let staging = directory.appending(path: ".site-packages.install", directoryHint: .isDirectory)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try? manager.removeItem(at: staging)
        } catch {
            continuation.finish(throwing: error)
            return stream
        }

        let process = Process()
        process.executableURL = python
        process.arguments = ["-I", "-m", "pip", "install", "--target", staging.path,
                             "--disable-pip-version-check", "--no-input", "--progress-bar", "off",
                             "--no-warn-script-location", "mlx-lm"]
        var environment = ProcessInfo.processInfo.environment
        environment["PIP_NO_CACHE_DIR"] = "1"
        environment["PYTHONUNBUFFERED"] = "1"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let log = LineBuffer()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            for line in log.append(data) { continuation.yield(line) }
        }
        process.terminationHandler = { process in
            let manager = FileManager.default
            pipe.fileHandleForReading.readabilityHandler = nil
            for line in log.append(pipe.fileHandleForReading.readDataToEndOfFile()) + log.flush() {
                continuation.yield(line)
            }
            guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                try? manager.removeItem(at: staging)
                if process.terminationReason == .uncaughtSignal { return continuation.finish() }
                return continuation.finish(throwing: Failure.installFailed(code: process.terminationStatus,
                                                                           log: log.tail))
            }
            do {
                guard isInstalled(at: staging) else {
                    throw Failure.installFailed(code: 0, log: log.tail)
                }
                MLXWorker.shared.shutdown()
                try? manager.removeItem(at: sitePackages)
                try manager.moveItem(at: staging, to: sitePackages)
                continuation.finish()
            } catch {
                try? manager.removeItem(at: staging)
                continuation.finish(throwing: error)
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

    /// Supprime le moteur (les modèles téléchargés restent).
    public static func uninstall() throws {
        MLXWorker.shared.shutdown()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// Libère la mémoire : arrête le processus MLX (il sera relancé à la demande).
    public static func unload() { MLXWorker.shared.shutdown() }
}

/// Découpe un flux d'octets en lignes de texte.
final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var lines: [String] = []

    /// Ajoute des octets et renvoie les lignes complètes.
    func append(_ data: Data) -> [String] {
        lock.withLock {
            pending.append(data)
            var complete: [String] = []
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...newline)
                complete.append(line)
            }
            keep(complete)
            return complete
        }
    }

    /// Renvoie le reste (dernière ligne sans retour à la ligne).
    func flush() -> [String] {
        lock.withLock {
            guard !pending.isEmpty else { return [] }
            let line = String(decoding: pending, as: UTF8.self)
            pending.removeAll()
            keep([line])
            return [line]
        }
    }

    /// Les dernières lignes (pour expliquer une erreur).
    var tail: String { lock.withLock { lines.joined(separator: "\n") } }

    private func keep(_ new: [String]) {
        lines.append(contentsOf: new)
        if lines.count > 20 { lines.removeFirst(lines.count - 20) }
    }
}

/// Processus Python qui garde le modèle MLX en mémoire et répond aux demandes,
/// une à la fois, en renvoyant le texte au fil de l'eau.
final class MLXWorker: @unchecked Sendable {
    static let shared = MLXWorker()

    enum Event: Sendable {
        case text(String)
        case done
        case failed(String)
    }

    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private var handlers: [Int: @Sendable (Event) -> Void] = [:]
    private var nextID = 1

    /// Lance une génération ; renvoie son numéro (pour l'arrêter).
    func generate(model: URL, instructions: String, prompt: String, maxTokens: Int, temperature: Double,
                  handler: @escaping @Sendable (Event) -> Void) -> Int {
        lock.lock()
        let id = nextID
        nextID += 1
        handlers[id] = handler
        lock.unlock()
        let message: [String: Any] = ["id": id, "model": model.path, "system": instructions, "prompt": prompt,
                                      "max_tokens": maxTokens, "temperature": temperature]
        do {
            try send(message)
        } catch {
            finish(id, with: .failed(String(describing: error)))
        }
        return id
    }

    /// Arrête une génération en cours.
    func stop(_ id: Int) {
        let running = lock.withLock { handlers[id] != nil }
        guard running else { return }
        try? send(["cmd": "stop", "id": id], start: false)
    }

    /// Arrête le processus (la mémoire du modèle est rendue au système).
    func shutdown() {
        lock.lock()
        let process = self.process
        let pending = handlers
        self.process = nil
        input = nil
        handlers = [:]
        lock.unlock()
        if let process, process.isRunning { process.terminate() }
        for handler in pending.values { handler(.done) }
    }

    var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }

    private func send(_ message: [String: Any], start: Bool = true) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0A)
        let handle = try lock.withLock { () -> FileHandle? in
            if input == nil, start { try launch() }
            return input
        }
        try handle?.write(contentsOf: data)
    }

    /// Démarre le processus Python (appelé sous verrou).
    private func launch() throws {
        guard MLXRuntime.isInstalled else { throw MLXRuntime.Failure.notInstalled }
        guard let python = MLXRuntime.python, let script = MLXRuntime.workerScript else {
            throw MLXRuntime.Failure.noPython
        }
        let process = Process()
        process.executableURL = python
        process.arguments = ["-I", "-u", script.path, MLXRuntime.sitePackages.path]
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONUNBUFFERED"] = "1"
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe()
        // Écrire vers un processus mort renvoie une erreur au lieu de tuer l'app (SIGPIPE).
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        let lines = LineBuffer()
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            for line in lines.append(data) { self?.receive(line) }
        }
        process.terminationHandler = { [weak self] ended in self?.ended(ended) }
        try process.run()
        self.process = process
        input = stdin.fileHandleForWriting
    }

    private func receive(_ line: String) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return }
        if let fatal = object["fatal"] as? String {
            failAll(fatal)
            return
        }
        guard let id = object["id"] as? Int else { return }
        if let text = object["t"] as? String {
            let handler = lock.withLock { handlers[id] }
            handler?(.text(text))
        } else if object["done"] != nil {
            finish(id, with: .done)
        } else if let error = object["error"] as? String {
            finish(id, with: .failed(error))
        }
    }

    private func finish(_ id: Int, with event: Event) {
        let handler = lock.withLock { handlers.removeValue(forKey: id) }
        handler?(event)
    }

    private func failAll(_ reason: String) {
        let pending = lock.withLock {
            let pending = handlers
            handlers = [:]
            return pending
        }
        for handler in pending.values { handler(.failed(reason)) }
    }

    private func ended(_ ended: Process) {
        let current = lock.withLock { () -> Bool in
            guard process === ended else { return false }
            process = nil
            input = nil
            return true
        }
        if current { failAll("MLX s'est arrêté (code \(ended.terminationStatus)).") }
    }
}
