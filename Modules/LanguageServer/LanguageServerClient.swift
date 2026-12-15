public import Foundation
import Synchronization

/// Client d'un serveur de langage (sourcekit-lsp, jedi-language-server…) lancé dans un processus.
///
/// Les messages partent sur l'entrée standard du serveur et reviennent sur sa sortie.
/// Les notifications envoyées avant la fin de l'initialisation sont gardées puis envoyées dans l'ordre.
public final class LanguageServerClient: Sendable {
    public typealias DiagnosticsHandler = @Sendable (URL, [LSPDiagnostic]) -> Void

    public let command: LanguageServerCommand
    public let root: URL
    private let onDiagnostics: DiagnosticsHandler
    private let onExit: @Sendable () -> Void

    private struct State: ~Copyable {
        var process: Process?
        var input: FileHandle?
        var decoder = LSPFrameDecoder()
        var nextID = 1
        var pending: [Int: CheckedContinuation<JSON?, Never>] = [:]
        var initialized = false
        var queued: [JSON] = []
        var versions: [URL: Int] = [:]
        var stopped = false
    }

    private let state = Mutex(State())

    public init(command: LanguageServerCommand, root: URL,
                onDiagnostics: @escaping DiagnosticsHandler,
                onExit: @escaping @Sendable () -> Void = {}) {
        self.command = command
        self.root = root
        self.onDiagnostics = onDiagnostics
        self.onExit = onExit
    }

    public var isRunning: Bool { state.withLock { $0.process?.isRunning == true && !$0.stopped } }

    // MARK: Cycle de vie

    /// Lance le serveur et l'initialise. Renvoie faux si le lancement ou l'initialisation échoue.
    @discardableResult
    public func start(timeout: Duration = .seconds(20)) async -> Bool {
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = root
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in command.environment { environment[key] = value }
        process.environment = environment
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        // Écrire vers un serveur mort renvoie une erreur au lieu de tuer l'app (SIGPIPE).
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.terminationHandler = { [weak self] _ in self?.handleTermination() }
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                self?.receive(data)
            }
        }
        do {
            try process.run()
        } catch {
            return false
        }
        state.withLock {
            $0.process = process
            $0.input = stdin.fileHandleForWriting
        }

        let params: JSON = [
            "processId": .number(Double(ProcessInfo.processInfo.processIdentifier)),
            "rootUri": .string(root.absoluteString),
            "rootPath": .string(root.path),
            "workspaceFolders": [["uri": .string(root.absoluteString), "name": .string(root.lastPathComponent)]],
            "clientInfo": ["name": "BetterCoding"],
            "capabilities": [
                "textDocument": [
                    "synchronization": ["didSave": false, "dynamicRegistration": false],
                    "publishDiagnostics": ["relatedInformation": false],
                    "definition": ["linkSupport": true],
                    "hover": ["contentFormat": ["plaintext", "markdown"]],
                    "rename": ["prepareSupport": false],
                ],
                "workspace": ["workspaceFolders": true, "configuration": true],
                "general": ["positionEncodings": ["utf-16"]],
            ],
        ]
        guard let result = await request("initialize", params: params, timeout: timeout, beforeInitialized: true),
              result["capabilities"] != nil else {
            stop()
            return false
        }
        let queued: [JSON] = state.withLock {
            $0.initialized = true
            let queued = $0.queued
            $0.queued = []
            return queued
        }
        write(["jsonrpc": "2.0", "method": "initialized", "params": [:]])
        for message in queued { write(message) }
        return true
    }

    /// Arrête le serveur (shutdown + exit, puis fin du processus s'il traîne).
    public func stop() {
        let (process, wasInitialized, pending) = state.withLock { state -> (Process?, Bool, [CheckedContinuation<JSON?, Never>]) in
            let alreadyStopped = state.stopped
            state.stopped = true
            let pending = Array(state.pending.values)
            state.pending = [:]
            return (alreadyStopped ? nil : state.process, state.initialized, pending)
        }
        for continuation in pending { continuation.resume(returning: nil) }
        guard let process else { return }
        if wasInitialized {
            writeRaw(["jsonrpc": "2.0", "id": .number(-1), "method": "shutdown"])
            writeRaw(["jsonrpc": "2.0", "method": "exit"])
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            if process.isRunning { process.terminate() }
        }
    }

    // MARK: Documents

    public func open(_ url: URL, languageID: String, text: String) {
        let version = state.withLock {
            $0.versions[url] = 1
            return 1
        }
        notify("textDocument/didOpen", params: [
            "textDocument": [
                "uri": .string(url.absoluteString), "languageId": .string(languageID),
                "version": .number(Double(version)), "text": .string(text),
            ],
        ])
    }

    /// Envoie le texte complet (synchronisation simple et sûre).
    public func change(_ url: URL, text: String) {
        let version = state.withLock {
            let next = ($0.versions[url] ?? 1) + 1
            $0.versions[url] = next
            return next
        }
        notify("textDocument/didChange", params: [
            "textDocument": ["uri": .string(url.absoluteString), "version": .number(Double(version))],
            "contentChanges": [["text": .string(text)]],
        ])
    }

    public func close(_ url: URL) {
        state.withLock { _ = $0.versions.removeValue(forKey: url) }
        notify("textDocument/didClose", params: ["textDocument": ["uri": .string(url.absoluteString)]])
    }

    /// Emplacements de la définition du symbole à cette position (vide si rien ou trop long).
    public func definition(of url: URL, at position: LSPPosition, timeout: Duration = .seconds(5)) async -> [LSPLocation] {
        let result = await request("textDocument/definition", params: [
            "textDocument": ["uri": .string(url.absoluteString)],
            "position": position.json,
        ], timeout: timeout)
        return LSPLocation.list(from: result)
    }

    /// Texte d'aide du symbole à cette position (type, documentation), nil si rien.
    public func hover(of url: URL, at position: LSPPosition, timeout: Duration = .seconds(3)) async -> String? {
        let result = await request("textDocument/hover", params: [
            "textDocument": ["uri": .string(url.absoluteString)],
            "position": position.json,
        ], timeout: timeout)
        return LSPHover.text(from: result)
    }

    /// Modifications pour renommer le symbole à cette position partout dans le projet (nil si impossible).
    public func rename(of url: URL, at position: LSPPosition, newName: String,
                       timeout: Duration = .seconds(10)) async -> LSPWorkspaceEdit? {
        let result = await request("textDocument/rename", params: [
            "textDocument": ["uri": .string(url.absoluteString)],
            "position": position.json,
            "newName": .string(newName),
        ], timeout: timeout)
        return LSPWorkspaceEdit(json: result)
    }

    // MARK: Envoi

    private func notify(_ method: String, params: JSON) {
        let message: JSON = ["jsonrpc": "2.0", "method": .string(method), "params": params]
        let sendNow: Bool = state.withLock {
            guard !$0.stopped else { return false }
            if $0.initialized { return true }
            $0.queued.append(message)
            return false
        }
        if sendNow { write(message) }
    }

    /// Envoie une requête et attend sa réponse (nil en cas d'erreur, d'arrêt ou de délai dépassé).
    func request(_ method: String, params: JSON, timeout: Duration, beforeInitialized: Bool = false) async -> JSON? {
        let id: Int? = state.withLock {
            guard !$0.stopped, $0.process != nil, beforeInitialized || $0.initialized else { return nil }
            defer { $0.nextID += 1 }
            return $0.nextID
        }
        guard let id else { return nil }
        let message: JSON = ["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params]
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            self?.complete(id: id, with: nil)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            let registered = state.withLock { state -> Bool in
                guard !state.stopped else { return false }
                state.pending[id] = continuation
                return true
            }
            if registered {
                write(message)
            } else {
                continuation.resume(returning: nil)
            }
        }
    }

    private func complete(id: Int, with result: JSON?) {
        let continuation = state.withLock { $0.pending.removeValue(forKey: id) }
        continuation?.resume(returning: result)
    }

    private func write(_ message: JSON) {
        guard state.withLock({ !$0.stopped }) else { return }
        writeRaw(message)
    }

    private func writeRaw(_ message: JSON) {
        let handle = state.withLock { $0.input }
        try? handle?.write(contentsOf: LSPFraming.encode(message))
    }

    // MARK: Réception

    private func receive(_ data: Data) {
        let messages = state.withLock { $0.decoder.append(data) }
        for message in messages { handle(message) }
    }

    private func handle(_ message: JSON) {
        let method = message["method"]?.stringValue
        let id = message["id"]
        switch (method, id) {
        case let (nil, id?):
            // Réponse à l'une de nos requêtes.
            guard let number = id.intValue else { return }
            complete(id: number, with: message["error"] == nil ? (message["result"] ?? .null) : nil)
        case let (method?, id?):
            // Requête du serveur : on répond poliment pour ne pas le bloquer.
            write(["jsonrpc": "2.0", "id": id, "result": Self.reply(to: method, params: message["params"])])
        case ("textDocument/publishDiagnostics", nil):
            if let publication = LSPDiagnostic.publication(from: message["params"]) {
                onDiagnostics(publication.url, publication.diagnostics)
            }
        default:
            break
        }
    }

    /// Réponse aux requêtes du serveur (configuration, enregistrement de capacités…).
    static func reply(to method: String, params: JSON?) -> JSON {
        switch method {
        case "workspace/configuration":
            let count = params?["items"]?.arrayValue?.count ?? 0
            return .array(Array(repeating: .null, count: count))
        case "workspace/workspaceFolders":
            return .null
        default:
            return .null
        }
    }

    private func handleTermination() {
        let pending = state.withLock { state -> [CheckedContinuation<JSON?, Never>] in
            state.stopped = true
            let pending = Array(state.pending.values)
            state.pending = [:]
            return pending
        }
        for continuation in pending { continuation.resume(returning: nil) }
        onExit()
    }
}
