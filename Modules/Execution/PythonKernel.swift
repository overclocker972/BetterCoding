public import Foundation
import Darwin
import os
public import Core

/// Fin d'une cellule exécutée par le noyau.
public enum KernelCellStatus: String, Sendable {
    /// La cellule s'est terminée sans erreur.
    case ok
    /// Une exception a été levée (la trace est arrivée en `.error`).
    case error
    /// Arrêtée par `interrupt()` (Ctrl-C) : les variables sont gardées.
    case interrupted
    /// Jamais exécutée : retirée de la file (interruption, erreur d'une cellule précédente).
    case cancelled
    /// Le processus du noyau s'est arrêté (plantage, `shutdown()`, démarrage impossible).
    case dead
}

/// Ce qui arrive pendant l'exécution d'une cellule, dans l'ordre.
public enum KernelEvent: Sendable, Equatable {
    /// Une sortie à afficher sous la cellule.
    case output(NotebookOutput)
    /// `input()` attend une réponse : la donner avec `provideInput(_:)`.
    case inputRequest(prompt: String, password: Bool)
    /// Fin de la cellule ; `count` est son numéro d'exécution (`In [n]`).
    case finished(count: Int?, status: KernelCellStatus)
}

/// Noyau Python persistant d'un notebook : les variables restent d'une cellule à l'autre.
///
/// Le processus (`bc_kernel.py`) démarre à la première exécution. Les cellules sont
/// envoyées une par une : la suivante part quand la précédente a fini. Pour
/// redémarrer, appeler `shutdown()` puis créer un nouveau noyau.
public final class PythonKernel: Sendable {
    public let interpreter: URL
    public let workingDirectory: URL
    public let extraPaths: [URL]
    public let sandboxed: Bool

    private struct Cell: Sendable {
        let id: String
        let code: String
        let stopOnError: Bool
        let continuation: AsyncStream<KernelEvent>.Continuation
    }

    private struct State {
        var started = false
        var stopping = false
        var dead = false
        var pid: pid_t?
        var current: Cell?
        var queue: [Cell] = []
        var pythonVersion: String?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let channel = DebugChannel()

    public init(interpreter: URL, workingDirectory: URL, extraPaths: [URL] = [], sandboxed: Bool) {
        self.interpreter = interpreter
        self.workingDirectory = workingDirectory
        self.extraPaths = extraPaths
        self.sandboxed = sandboxed
    }

    /// Le processus tourne (ou va démarrer à la première cellule).
    public var isAlive: Bool { state.withLock { !$0.dead && !$0.stopping } }

    /// Une cellule est en cours ou en attente.
    public var isBusy: Bool { state.withLock { $0.current != nil || !$0.queue.isEmpty } }

    /// Version de Python annoncée par le noyau, une fois démarré.
    public var pythonVersion: String? { state.withLock { $0.pythonVersion } }

    /// Exécute une cellule. Le flux se termine après `.finished`.
    /// - Parameter stopOnError: si la cellule échoue, les cellules en attente sont annulées
    ///   (« tout exécuter » s'arrête à la première erreur).
    public func execute(_ code: String, stopOnError: Bool = false) -> AsyncStream<KernelEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(4096)) { continuation in
            enqueue(Cell(id: UUID().uuidString, code: code, stopOnError: stopOnError, continuation: continuation))
        }
    }

    /// Arrête la cellule en cours (comme Ctrl-C) et annule celles en attente.
    public func interrupt() {
        let (pid, cancelled) = state.withLock { state -> (pid_t?, [Cell]) in
            let queue = state.queue
            state.queue = []
            return (state.current != nil ? state.pid : nil, queue)
        }
        for cell in cancelled { Self.finish(cell, count: nil, status: .cancelled) }
        if let pid { kill(pid, SIGINT) }
    }

    /// Répond à une demande `input()`.
    public func provideInput(_ text: String) {
        send(["type": "input", "text": text])
    }

    /// Arrête le noyau : la cellule en cours et celles en attente finissent en `.dead`.
    public func shutdown() {
        let (pid, orphans) = state.withLock { state -> (pid_t?, [Cell]) in
            state.stopping = true
            guard !state.started else { return (state.pid, []) }
            // Jamais démarré : rien à attendre.
            state.dead = true
            let orphans = (state.current.map { [$0] } ?? []) + state.queue
            state.current = nil
            state.queue = []
            return (nil, orphans)
        }
        channel.close()
        if let pid { ProcessSpawner.killGroup(pid) }
        for cell in orphans { Self.finish(cell, count: nil, status: .dead) }
    }

    // MARK: - File d'attente

    private func enqueue(_ cell: Cell) {
        enum Decision { case refuse, start, run, wait }
        let decision = state.withLock { state -> Decision in
            if state.dead || state.stopping { return .refuse }
            if state.current != nil {
                state.queue.append(cell)
                return .wait
            }
            state.current = cell
            if !state.started {
                state.started = true
                return .start
            }
            return .run
        }
        switch decision {
        case .refuse:
            Self.finish(cell, count: nil, status: .dead)
        case .start:
            launch()
            submit(cell)
        case .run:
            submit(cell)
        case .wait:
            break
        }
    }

    private func submit(_ cell: Cell) {
        // Si le processus est mort, l'écriture échoue et la fin du processus termine la cellule.
        send(["type": "execute", "id": cell.id, "code": cell.code])
    }

    private func send(_ message: [String: String]) {
        guard var line = try? JSONSerialization.data(withJSONObject: message) else { return }
        line.append(0x0A)
        _ = channel.write(line)
    }

    private static func finish(_ cell: Cell, count: Int?, status: KernelCellStatus) {
        cell.continuation.yield(.finished(count: count, status: status))
        cell.continuation.finish()
    }

    // MARK: - Processus

    private func launch() {
        let scratch: URL
        let process: SpawnedProcess
        do {
            scratch = try PythonRunner.makeScratch()
            let options = try JSONSerialization.data(withJSONObject: ["extra_paths": extraPaths.map(\.path)])
            do {
                process = try PythonRunner(interpreter: interpreter).spawn(
                    scratch: scratch,
                    safeMode: sandboxed,
                    mode: .kernel(options: String(decoding: options, as: UTF8.self)),
                    workingDirectory: workingDirectory.path
                )
            } catch {
                try? FileManager.default.removeItem(at: scratch)
                throw error
            }
        } catch {
            Log.app.error("Noyau Python impossible à lancer : \(String(describing: error))")
            channel.close()
            died()
            return
        }

        let stopping = state.withLock { state -> Bool in
            state.pid = process.pid
            return state.stopping
        }
        channel.processID = process.pid
        if let stdin = process.stdin { channel.attach(stdin) }
        if stopping { ProcessSpawner.killGroup(process.pid) }

        let readers = DispatchGroup()
        let queue = DispatchQueue.global(qos: .userInitiated)
        for (fd, name) in [(process.stdout, "stdout"), (process.stderr, "stderr")] {
            queue.async(group: readers) { [self] in
                var decoder = UTF8ChunkDecoder()
                readChunks(fd) { bytes in
                    let text = decoder.decode(bytes)
                    if !text.isEmpty { emit(.output(.stream(name, text)), to: nil) }
                }
            }
        }
        queue.async(group: readers) { [self] in
            var pending: [UInt8] = []
            readChunks(process.proto) { bytes in
                pending += bytes
                while let newline = pending.firstIndex(of: 0x0A) {
                    let line = Data(pending[..<newline])
                    pending.removeSubrange(...newline)
                    handle(line)
                }
            }
        }
        readers.notify(queue: queue) { [self] in
            var status: Int32 = 0
            while waitpid(process.pid, &status, 0) == -1 && errno == EINTR {}
            ProcessSpawner.killGroup(process.pid)
            channel.close()
            try? FileManager.default.removeItem(at: scratch)
            died()
        }
    }

    /// Le processus est fini : toutes les cellules restantes finissent en `.dead`.
    private func died() {
        let orphans = state.withLock { state -> [Cell] in
            state.dead = true
            state.pid = nil
            let orphans = (state.current.map { [$0] } ?? []) + state.queue
            state.current = nil
            state.queue = []
            return orphans
        }
        for cell in orphans { Self.finish(cell, count: nil, status: .dead) }
    }

    // MARK: - Messages du noyau

    private struct Message: Decodable {
        var type: String
        var id: String?
        var name: String?
        var text: String?
        var data: [String: String]?
        var count: Int?
        var ename: String?
        var evalue: String?
        var traceback: [String]?
        var prompt: String?
        var password: Bool?
        var status: String?
        var python: String?
    }

    /// Envoie un événement à la cellule en cours (`id` nil : celle qui tourne, quelle qu'elle soit).
    private func emit(_ event: KernelEvent, to id: String?) {
        let cell = state.withLock { state -> Cell? in
            guard let current = state.current, id == nil || current.id == id else { return nil }
            return current
        }
        cell?.continuation.yield(event)
    }

    private func handle(_ line: Data) {
        guard let message = try? JSONDecoder().decode(Message.self, from: line) else {
            Log.app.error("Message du noyau illisible : \(String(decoding: line.prefix(200), as: UTF8.self))")
            return
        }
        switch message.type {
        case "ready":
            state.withLock { $0.pythonVersion = message.python }
        case "stream":
            emit(.output(.stream(message.name ?? "stdout", message.text ?? "")), to: message.id)
        case "display":
            emit(.output(NotebookOutput(.displayData(data: Self.bundle(message.data)))), to: message.id)
        case "result":
            emit(.output(NotebookOutput(.executeResult(data: Self.bundle(message.data), executionCount: message.count))),
                 to: message.id)
        case "error":
            emit(.output(NotebookOutput(.error(
                name: message.ename ?? "Error", value: message.evalue ?? "", traceback: message.traceback ?? []
            ))), to: message.id)
        case "input_request":
            emit(.inputRequest(prompt: message.prompt ?? "", password: message.password ?? false), to: message.id)
        case "done":
            done(id: message.id, count: message.count, status: KernelCellStatus(rawValue: message.status ?? "") ?? .ok)
        default:
            break
        }
    }

    private func done(id: String?, count: Int?, status: KernelCellStatus) {
        let (finished, cancelled, next) = state.withLock { state -> (Cell?, [Cell], Cell?) in
            // Un second `done` (Ctrl-C pendant l'envoi du premier) ne correspond plus à rien.
            guard let current = state.current, current.id == id else { return (nil, [], nil) }
            var cancelled: [Cell] = []
            if status != .ok && current.stopOnError {
                cancelled = state.queue
                state.queue = []
            }
            state.current = state.queue.isEmpty ? nil : state.queue.removeFirst()
            return (current, cancelled, state.current)
        }
        if let finished { Self.finish(finished, count: count, status: status) }
        for cell in cancelled { Self.finish(cell, count: nil, status: .cancelled) }
        if let next { submit(next) }
    }

    /// Données d'affichage au format des fichiers .ipynb : texte en lignes, images en base64.
    private static func bundle(_ data: [String: String]?) -> [String: NotebookJSON] {
        var result: [String: NotebookJSON] = [:]
        for (mime, value) in data ?? [:] {
            let binary = mime.hasPrefix("image/") && mime != "image/svg+xml"
            result[mime] = binary ? .string(value) : NotebookJSON.lines(value)
        }
        return result
    }
}
