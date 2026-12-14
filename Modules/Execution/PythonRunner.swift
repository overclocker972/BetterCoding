public import Foundation
import Darwin
import os
import Core

/// Paramètres d'une exécution.
public struct PythonRunRequest: Sendable {
    public var code: String
    /// Nom affiché dans les erreurs et les traces (ex. `main.py`).
    public var fileName: String
    /// Bloque l'écriture de fichiers, le réseau et les sous-processus.
    public var safeMode: Bool
    /// Temps réel maximal avant d'arrêter le processus.
    public var timeout: Duration
    /// Dossier de travail du script (dossier du projet).
    public var workingDirectory: URL
    /// Enregistre les valeurs à afficher en bout de ligne (léger surcoût).
    public var inlineValues: Bool
    /// Dossiers de paquets ajoutés à la fin de `sys.path` (venv du projet, paquets installés avec pip).
    public var extraPaths: [URL]

    public init(
        code: String,
        fileName: String = "main.py",
        safeMode: Bool = true,
        timeout: Duration = .seconds(5),
        workingDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        inlineValues: Bool = true,
        extraPaths: [URL] = []
    ) {
        self.code = code
        self.fileName = fileName
        self.safeMode = safeMode
        self.timeout = timeout
        self.workingDirectory = workingDirectory
        self.inlineValues = inlineValues
        self.extraPaths = extraPaths
    }
}

/// Fin d'une exécution.
public enum PythonExit: Sendable, Equatable {
    /// Le processus s'est terminé normalement avec ce code de sortie.
    case exited(Int32)
    /// Le processus a été tué par un signal (ex. limite CPU, plantage natif).
    case signaled(Int32)
    /// Dépassement du temps maximal (boucle infinie…).
    case timedOut
    /// Trop de texte produit sur la sortie : arrêt préventif.
    case outputLimitExceeded
    /// Annulé (nouvelle frappe, bouton Stop).
    case cancelled
    /// Le processus n'a pas pu démarrer.
    case failedToStart(String)
}

/// Événements diffusés pendant une exécution, dans l'ordre d'arrivée.
public enum PythonRunEvent: Sendable, Equatable {
    case stdout(String)
    case stderr(String)
    case message(RuntimeMessage)
    case finished(PythonExit)
}

/// Exécute du code Python dans un **processus séparé**.
///
/// Un plantage, une boucle infinie ou une explosion mémoire du code utilisateur
/// ne touche jamais l'app : le processus est tué au délai, à l'annulation de la
/// tâche (nouvelle frappe) ou si la sortie dépasse `maxOutputBytes`.
public struct PythonRunner: Sendable {
    public let interpreter: URL
    public var maxOutputBytes = 2_000_000
    /// Réserve de processus préparés à l'avance (mode Live). `nil` : toujours à froid.
    public var warmPool: WarmPool?

    public init(interpreter: URL, warmPool: WarmPool? = nil) {
        self.interpreter = interpreter
        self.warmPool = warmPool
    }

    /// Dossier du runtime Python (runner.py + shims) embarqué dans le module.
    static var runtimeDirectory: URL {
        Bundle.module.resourceURL!.appending(path: "Runtime")
    }

    /// Lance l'exécution. Abandonner le flux (annuler la tâche qui l'itère) tue le processus.
    public func run(_ request: PythonRunRequest) -> AsyncStream<PythonRunEvent> {
        AsyncStream { continuation in
            let job = Job()
            continuation.onTermination = { _ in job.cancel() }
            do {
                try start(request, job: job, continuation: continuation, debug: nil, interactive: nil)
            } catch {
                continuation.yield(.finished(.failedToStart(String(describing: error))))
                continuation.finish()
            }
        }
    }

    /// Lance le code sous le débogueur : il s'arrête aux points d'arrêt et attend les ordres
    /// envoyés par `PythonDebugSession.send`. Pas de limite de temps (l'utilisateur réfléchit).
    public func debug(_ request: PythonRunRequest, breakpoints: Set<Int>, stopOnEntry: Bool = false) -> PythonDebugSession {
        let channel = DebugChannel()
        let settings = DebugSettings(breakpoints: breakpoints.sorted(), stopOnEntry: stopOnEntry, channel: channel)
        let events = AsyncStream<PythonRunEvent> { continuation in
            let job = Job()
            continuation.onTermination = { _ in
                job.cancel()
                channel.close()
            }
            do {
                try start(request, job: job, continuation: continuation, debug: settings, interactive: nil)
            } catch {
                continuation.yield(.finished(.failedToStart(String(describing: error))))
                continuation.finish()
            }
        }
        return PythonDebugSession(events: events, channel: channel)
    }

    /// Lance un programme interactif, sans limite de temps (il tourne jusqu'à l'abandon du flux).
    /// - pygame : les images arrivent en `.message(.frame)`, le clavier et la souris partent
    ///   par `PythonInteractiveSession.send` ;
    /// - tkinter, Qt : vraie fenêtre sans bordure, que l'app place sur l'aperçu
    ///   (`.place`, `.visibility`).
    public func interactive(_ request: PythonRunRequest, kind: InteractiveKind = .pygame) -> PythonInteractiveSession {
        let channel = DebugChannel()
        let events = AsyncStream<PythonRunEvent>(bufferingPolicy: .bufferingNewest(256)) { continuation in
            let job = Job()
            continuation.onTermination = { _ in
                job.cancel()
                channel.close()
            }
            do {
                try start(request, job: job, continuation: continuation, debug: nil, interactive: (channel, kind))
            } catch {
                continuation.yield(.finished(.failedToStart(String(describing: error))))
                continuation.finish()
            }
        }
        return PythonInteractiveSession(events: events, channel: channel)
    }

    private func start(
        _ request: PythonRunRequest,
        job: Job,
        continuation: AsyncStream<PythonRunEvent>.Continuation,
        debug: DebugSettings?,
        interactive: (channel: DebugChannel, kind: InteractiveKind)?
    ) throws {
        // Débogueur et jeux : processus à froid, sans délai, qui lit les ordres de l'app sur stdin.
        let longLived = debug != nil || interactive != nil
        let inputChannel = debug?.channel ?? interactive?.channel
        var options: [String: Any] = [
            "safe_mode": request.safeMode,
            "file_name": request.fileName,
            "inline_values": request.inlineValues,
            "cpu_seconds": max(1, Int(request.timeout.components.seconds) + 1),
        ]
        if !request.extraPaths.isEmpty {
            options["extra_paths"] = request.extraPaths.map(\.path)
        }
        if let debug {
            options["inline_values"] = false
            options["debug"] = ["breakpoints": debug.breakpoints, "stop_on_entry": debug.stopOnEntry] as [String: Any]
        }
        if let interactive {
            options["inline_values"] = false
            options["interactive"] = interactive.kind.rawValue
            options["cpu_seconds"] = 0
        }
        let key = WarmPool.Key(interpreter: interpreter.path, safeMode: request.safeMode)
        let launched: (process: SpawnedProcess, scratch: URL)
        if !longLived, let warm = warmPool?.take(key), dispatch(request, options: options, to: warm) {
            launched = (warm.process, warm.scratch)
        } else {
            let scratch = try Self.makeScratch()
            let codeFile = scratch.appending(path: "code.py")
            try request.code.write(to: codeFile, atomically: false, encoding: .utf8)
            let optionsJSON = String(decoding: try JSONSerialization.data(withJSONObject: options), as: UTF8.self)
            let process = try spawn(
                scratch: scratch,
                safeMode: request.safeMode,
                mode: .cold(codeFile: codeFile, options: optionsJSON),
                workingDirectory: request.workingDirectory.path,
                stdinPipe: longLived
            )
            launched = (process, scratch)
        }
        let process = launched.process
        let scratch = launched.scratch
        if !longLived { refill(key) }
        if let inputChannel, let stdin = process.stdin { inputChannel.attach(stdin) }

        job.attach(pid: process.pid)
        interactive?.channel.processID = process.pid

        let readers = DispatchGroup()
        let outputBudget = OutputBudget(limit: interactive != nil ? max(maxOutputBytes, 8_000_000) : maxOutputBytes)

        func readText(_ fd: Int32, _ wrap: @escaping @Sendable (String) -> PythonRunEvent) {
            readers.enter()
            Thread.detachNewThread {
                var decoder = UTF8ChunkDecoder()
                readChunks(fd) { bytes in
                    if !outputBudget.consume(bytes.count) {
                        job.terminate(reason: .outputLimitExceeded)
                        return
                    }
                    let text = decoder.decode(bytes)
                    if !text.isEmpty { continuation.yield(wrap(text)) }
                }
                readers.leave()
            }
        }

        readText(process.stdout) { .stdout($0) }
        readText(process.stderr) { .stderr($0) }

        readers.enter()
        Thread.detachNewThread {
            var buffer = [UInt8]()
            let decoder = JSONDecoder()
            readChunks(process.proto) { bytes in
                buffer += bytes
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Array(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    if let message = try? decoder.decode(RuntimeMessage.self, from: Data(line)) {
                        continuation.yield(.message(message))
                    } else {
                        Log.app.error("Message runtime illisible : \(String(decoding: line, as: UTF8.self))")
                    }
                }
            }
            readers.leave()
        }

        // Délai maximal : boucles infinies, attentes…
        let timeout = request.timeout
        let watchdog = Task.detached {
            guard !longLived else { return }
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { job.terminate(reason: .timedOut) }
        }

        readers.notify(queue: .global()) {
            var status: Int32 = 0
            while waitpid(process.pid, &status, 0) == -1 && errno == EINTR {}
            watchdog.cancel()
            inputChannel?.close()
            // Tue d'éventuels petits-enfants restés dans le groupe.
            ProcessSpawner.killGroup(process.pid)
            try? FileManager.default.removeItem(at: scratch)

            let exit: PythonExit
            if let reason = job.terminationReason {
                exit = reason
            } else if status & 0x7F == 0 {
                exit = .exited((status >> 8) & 0xFF)
            } else {
                exit = .signaled(status & 0x7F)
            }
            continuation.yield(.finished(exit))
            continuation.finish()
        }
    }
}

// MARK: - Lancement

extension PythonRunner {
    enum LaunchMode {
        /// Exécute directement ce fichier avec ces options (JSON).
        case cold(codeFile: URL, options: String)
        /// Précharge numpy/matplotlib puis attend son ordre sur stdin.
        case warm
        /// Noyau persistant des notebooks (`bc_kernel.py`) avec ces options (JSON).
        case kernel(options: String)
    }

    /// Dossier temporaire propre à un processus (son TMPDIR).
    static func makeScratch() throws -> URL {
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "BetterCoding/run-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        return scratch
    }

    /// Caches persistants (police matplotlib…) : sinon reconstruits à chaque exécution.
    static var cacheDirectory: URL {
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/python", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: cache.appending(path: "matplotlib"), withIntermediateDirectories: true)
        return cache
    }

    func spawn(
        scratch: URL, safeMode: Bool, mode: LaunchMode, workingDirectory: String, stdinPipe: Bool = false
    ) throws -> SpawnedProcess {
        let cache = Self.cacheDirectory
        var environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "LANG": "en_US.UTF-8",
            "TMPDIR": scratch.path,
            "BC_SCRATCH": scratch.path,
            "MPLBACKEND": "module://bc_matplotlib",
            "BC_CACHE": cache.path,
            "MPLCONFIGDIR": cache.appending(path: "matplotlib").path,
        ]

        // -u : sorties non tamponnées ; -E : ignore PYTHONPATH & co ; -B : pas de .pyc.
        var executable = interpreter.path
        var arguments = ["-u", "-E", "-B", Self.runtimeDirectory.appending(path: "runner.py").path]
        switch mode {
        case .cold(let codeFile, let options):
            arguments.append(codeFile.path)
            environment["BC_OPTIONS"] = options
        case .warm:
            arguments.append("--warm")
        case .kernel(let options):
            arguments[3] = Self.runtimeDirectory.appending(path: "bc_kernel.py").path
            environment["BC_OPTIONS"] = options
            environment["MPLBACKEND"] = "module://bc_kernel_mpl"
        }
        if safeMode, let sandbox = SystemSandbox.wrap(
            executable: executable, arguments: arguments, writable: [scratch, cache]
        ) {
            (executable, arguments) = sandbox
        }

        return try ProcessSpawner.spawn(
            executable: executable,
            arguments: arguments,
            environment: environment,
            workingDirectory: workingDirectory,
            stdinPipe: mode.needsStdin || stdinPipe
        )
    }

    /// Confie le code à un processus chaud. `false` : il faut repartir à froid.
    func dispatch(_ request: PythonRunRequest, options: [String: Any], to warm: WarmPool.Idle) -> Bool {
        let codeFile = warm.scratch.appending(path: "code.py")
        let order: [String: Any] = [
            "code_path": codeFile.path,
            "options": options,
            "cwd": request.workingDirectory.path,
        ]
        guard let stdin = warm.process.stdin,
              (try? request.code.write(to: codeFile, atomically: false, encoding: .utf8)) != nil,
              var line = try? JSONSerialization.data(withJSONObject: order)
        else {
            WarmPool.discard(warm)
            return false
        }
        line.append(0x0A)
        let written = line.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let count = write(stdin, buffer.baseAddress! + offset, buffer.count - offset)
                if count > 0 { offset += count } else if count == -1 && errno == EINTR { continue } else { return false }
            }
            return true
        }
        guard written else {
            WarmPool.discard(warm)
            return false
        }
        close(stdin)
        return true
    }

    /// Prépare dès maintenant un processus chaud (ouverture d'un projet en mode Live).
    public func prewarm(safeMode: Bool) {
        refill(WarmPool.Key(interpreter: interpreter.path, safeMode: safeMode))
    }

    /// Prépare en arrière-plan le processus de la prochaine exécution.
    func refill(_ key: WarmPool.Key) {
        guard let pool = warmPool, pool.isEmpty(key) else { return }
        let runner = self
        DispatchQueue.global(qos: .utility).async {
            guard pool.isEmpty(key), let scratch = try? Self.makeScratch() else { return }
            do {
                let process = try runner.spawn(
                    scratch: scratch, safeMode: key.safeMode, mode: .warm, workingDirectory: scratch.path
                )
                pool.put(key, WarmPool.Idle(process: process, scratch: scratch))
            } catch {
                try? FileManager.default.removeItem(at: scratch)
                Log.app.error("Processus Python chaud impossible : \(String(describing: error))")
            }
        }
    }
}

extension PythonRunner.LaunchMode {
    /// Le processus lit ses ordres sur stdin.
    var needsStdin: Bool {
        if case .cold = self { false } else { true }
    }
}

// MARK: - Débogueur

/// Ordre donné au débogueur pendant une pause.
public enum DebugCommand: String, Sendable {
    /// Entre dans la fonction appelée.
    case stepInto = "step"
    /// Passe à la ligne suivante sans entrer dans les fonctions.
    case stepOver = "next"
    /// Termine la fonction courante.
    case stepOut = "return"
    /// Continue jusqu'au prochain point d'arrêt.
    case resume = "continue"
    /// Arrête le programme.
    case stop
}

/// Exécution en cours sous le débogueur.
public struct PythonDebugSession: Sendable {
    /// Événements (sorties, `.message(.paused)`, fin). Abandonner le flux tue le processus.
    public let events: AsyncStream<PythonRunEvent>
    let channel: DebugChannel

    /// Envoie un ordre au programme en pause ; `breakpoints` remplace les points d'arrêt.
    /// `false` si le programme est déjà terminé.
    @discardableResult
    public func send(_ command: DebugCommand, breakpoints: Set<Int>? = nil) -> Bool {
        var order: [String: Any] = ["cmd": command.rawValue]
        if let breakpoints { order["breakpoints"] = breakpoints.sorted() }
        guard var line = try? JSONSerialization.data(withJSONObject: order) else { return false }
        line.append(0x0A)
        return channel.write(line)
    }
}

// MARK: - Programmes interactifs (jeux, fenêtres)

/// Bibliothèque graphique du programme interactif.
public enum InteractiveKind: String, Sendable {
    case pygame
    case tkinter
    /// PyQt5/6 ou PySide2/6, installé par l'utilisateur (Qt n'est pas fourni avec l'app).
    case qt
    /// Vue SwiftUI compilée avec swiftc (aperçu de fichier `.swift`).
    case swiftui

    /// Vraie fenêtre du programme, posée sur l'aperçu (et non des images envoyées à l'app).
    public var usesNativeWindow: Bool { self != .pygame }
}

/// Action du joueur envoyée au jeu. Les touches portent leur nom SDL (`left`, `space`, `a`…).
public enum InteractiveInput: Sendable, Equatable {
    case keyDown(key: String, text: String = "", modifiers: [String] = [])
    case keyUp(key: String, modifiers: [String] = [])
    case mouseMove(x: Int, y: Int)
    /// `button` : 1 gauche, 2 milieu, 3 droit.
    case mouseDown(x: Int, y: Int, button: Int)
    case mouseUp(x: Int, y: Int, button: Int)
    case wheel(dx: Int, dy: Int)
    /// Demande au jeu de se fermer (événement QUIT).
    case quit
    /// tkinter : rectangle du panneau d'aperçu, en points depuis le coin haut-gauche
    /// de l'écran principal. La fenêtre s'y centre à sa taille naturelle.
    case place(x: Double, y: Double, width: Double, height: Double)
    /// tkinter : montre ou cache la fenêtre (panneau caché, autre app au premier plan…).
    case visibility(Bool)

    var json: [String: Any] {
        switch self {
        case .keyDown(let key, let text, let modifiers): ["type": "keydown", "key": key, "text": text, "mods": modifiers]
        case .keyUp(let key, let modifiers): ["type": "keyup", "key": key, "mods": modifiers]
        case .mouseMove(let x, let y): ["type": "mousemove", "x": x, "y": y]
        case .mouseDown(let x, let y, let button): ["type": "mousedown", "x": x, "y": y, "button": button]
        case .mouseUp(let x, let y, let button): ["type": "mouseup", "x": x, "y": y, "button": button]
        case .wheel(let dx, let dy): ["type": "wheel", "dx": dx, "dy": dy]
        case .quit: ["type": "quit"]
        case .place(let x, let y, let width, let height): ["type": "place", "x": x, "y": y, "w": width, "h": height]
        case .visibility(let visible): ["type": "visibility", "visible": visible]
        }
    }
}

/// Jeu en cours d'exécution.
public struct PythonInteractiveSession: Sendable {
    /// Événements (sorties, `.message(.frame)`, fin). Abandonner le flux tue le processus.
    public let events: AsyncStream<PythonRunEvent>
    let channel: DebugChannel

    /// Numéro du processus Python, une fois lancé.
    public var processID: pid_t? { channel.processID }

    /// Transmet une action du joueur. `false` si le jeu est terminé.
    @discardableResult
    public func send(_ input: InteractiveInput) -> Bool {
        guard var line = try? JSONSerialization.data(withJSONObject: input.json) else { return false }
        line.append(0x0A)
        return channel.write(line)
    }
}

struct DebugSettings: Sendable {
    var breakpoints: [Int]
    var stopOnEntry: Bool
    let channel: DebugChannel
}

/// Extrémité d'écriture du stdin du processus débogué, protégée par un verrou.
final class DebugChannel: Sendable {
    private struct State {
        var fd: Int32?
        /// Messages envoyés avant que le processus existe (ex. compilation SwiftUI en cours).
        var pending = Data()
        var closed = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let pid = OSAllocatedUnfairLock<pid_t?>(initialState: nil)
    private static let pendingLimit = 64 * 1024

    var processID: pid_t? {
        get { pid.withLock { $0 } }
        set { pid.withLock { $0 = newValue } }
    }

    func attach(_ descriptor: Int32) {
        state.withLock { state in
            guard !state.closed else { Darwin.close(descriptor); return }
            if !state.pending.isEmpty {
                _ = Self.writeAll(state.pending, to: descriptor)
                state.pending = Data()
            }
            state.fd = descriptor
        }
    }

    func write(_ data: Data) -> Bool {
        state.withLock { state -> Bool in
            guard !state.closed else { return false }
            guard let descriptor = state.fd else {
                guard state.pending.count + data.count <= Self.pendingLimit else { return false }
                state.pending.append(data)
                return true
            }
            return Self.writeAll(data, to: descriptor)
        }
    }

    func close() {
        state.withLock { state in
            if let descriptor = state.fd { Darwin.close(descriptor) }
            state.fd = nil
            state.pending = Data()
            state.closed = true
        }
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if count > 0 { offset += count } else if count == -1 && errno == EINTR { continue } else { return false }
            }
            return true
        }
    }
}

// MARK: - Outils internes

/// État partagé d'une exécution, protégé par un verrou.
private final class Job: Sendable {
    private struct State {
        var pid: pid_t?
        var reason: PythonExit?
        var cancelledBeforeStart = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func attach(pid: pid_t) {
        let killNow = state.withLock { state -> Bool in
            state.pid = pid
            return state.cancelledBeforeStart
        }
        if killNow { ProcessSpawner.killGroup(pid) }
    }

    func cancel() { terminate(reason: .cancelled) }

    /// Tue le processus ; seule la première raison est retenue.
    func terminate(reason: PythonExit) {
        let pid = state.withLock { state -> pid_t? in
            if state.reason == nil { state.reason = reason }
            if state.pid == nil { state.cancelledBeforeStart = true }
            return state.pid
        }
        if let pid { ProcessSpawner.killGroup(pid) }
    }

    var terminationReason: PythonExit? { state.withLock { $0.reason } }
}

/// Budget d'octets de sortie partagé entre stdout et stderr.
final class OutputBudget: Sendable {
    private let remaining: OSAllocatedUnfairLock<Int>
    init(limit: Int) { remaining = OSAllocatedUnfairLock(initialState: limit) }
    func consume(_ count: Int) -> Bool {
        remaining.withLock { value in
            value -= count
            return value >= 0
        }
    }
}

/// Lit un descripteur par blocs jusqu'à la fin, puis le ferme.
func readChunks(_ fd: Int32, _ body: ([UInt8]) -> Void) {
    var buffer = [UInt8](repeating: 0, count: 16_384)
    while true {
        let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        if count > 0 {
            body(Array(buffer[0..<count]))
        } else if count == 0 || errno != EINTR {
            break
        }
    }
    close(fd)
}

/// Décode de l'UTF-8 reçu par morceaux sans couper un caractère en deux.
struct UTF8ChunkDecoder {
    private var pending: [UInt8] = []

    mutating func decode(_ bytes: [UInt8]) -> String {
        pending += bytes
        // Recule jusqu'au début du dernier caractère s'il est incomplet.
        var end = pending.count
        var back = 0
        while back < 4, end - back - 1 >= 0 {
            let byte = pending[end - back - 1]
            if byte & 0xC0 == 0x80 { back += 1; continue }    // octet de continuation
            let needed = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            if needed > back + 1 { end -= back + 1 }
            break
        }
        let text = String(decoding: pending[0..<end], as: UTF8.self)
        pending.removeFirst(end)
        return text
    }
}
