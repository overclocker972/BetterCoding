public import Foundation
import Darwin
import os

/// Demande d'exécution d'un fichier dans un autre langage que Python.
public struct CodeRunRequest: Sendable {
    public var code: String
    /// Nom du fichier (ex. `main.c`) : son extension choisit le langage.
    public var fileName: String
    public var language: CodeLanguage
    /// Exécute le programme dans le bac à sable du système (pas de réseau,
    /// pas de sous-processus, écriture seulement dans le dossier temporaire).
    public var sandboxed: Bool
    /// Temps réel maximal du programme (la compilation a sa propre limite).
    public var timeout: Duration
    /// Dossier de travail du programme (dossier du projet).
    public var workingDirectory: URL

    public init(
        code: String,
        fileName: String,
        language: CodeLanguage,
        sandboxed: Bool = true,
        timeout: Duration = .seconds(5),
        workingDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.code = code
        self.fileName = fileName
        self.language = language
        self.sandboxed = sandboxed
        self.timeout = timeout
        self.workingDirectory = workingDirectory
    }
}

/// Compile (si besoin) puis exécute du code JavaScript, C, Swift, Go, Rust…
/// avec les outils installés sur le Mac. Émet les mêmes événements que
/// `PythonRunner`, pour réutiliser la console et l'onglet Problèmes.
public struct CodeRunner: Sendable {
    public let tools: ToolchainLocator
    public var maxOutputBytes = 2_000_000
    /// Limite de la compilation (swiftc, rustc… peuvent être lents au premier lancement).
    public var compileTimeout: Duration = .seconds(60)

    public init(tools: ToolchainLocator = .shared) {
        self.tools = tools
    }

    /// `true` si l'outil nécessaire est installé.
    public func isAvailable(_ language: CodeLanguage) -> Bool {
        let temporary = FileManager.default.temporaryDirectory
        return language.plan(
            source: temporary.appending(path: "main"), scratch: temporary.appending(path: "BetterCoding-probe"),
            workingDirectory: temporary, tools: tools
        ) != nil
    }

    public func run(_ request: CodeRunRequest) -> AsyncStream<PythonRunEvent> {
        AsyncStream { continuation in
            let job = CodeJob()
            continuation.onTermination = { _ in job.cancel() }
            let runner = self
            Thread.detachNewThread {
                runner.execute(request, job: job, continuation: continuation)
                continuation.finish()
            }
        }
    }

    // MARK: - Exécution

    private func execute(_ request: CodeRunRequest, job: CodeJob, continuation: AsyncStream<PythonRunEvent>.Continuation) {
        let scratch: URL
        do {
            scratch = try PythonRunner.makeScratch()
        } catch {
            continuation.yield(.finished(.failedToStart(String(describing: error))))
            return
        }
        defer { try? FileManager.default.removeItem(at: scratch) }

        var fileName = (request.fileName as NSString).lastPathComponent
        if fileName.isEmpty { fileName = "main" }
        let source = scratch.appending(path: fileName)
        do {
            try request.code.write(to: source, atomically: false, encoding: .utf8)
        } catch {
            continuation.yield(.finished(.failedToStart(String(describing: error))))
            return
        }

        guard let steps = request.language.plan(
            source: source, scratch: scratch, workingDirectory: request.workingDirectory, tools: tools
        ) else {
            continuation.yield(.finished(.failedToStart(Self.missingToolMessage(request.language))))
            return
        }

        var environment = [
            "PATH": tools.pathVariable,
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "LANG": "en_US.UTF-8",
            "TMPDIR": scratch.path,
            "TERM": "dumb",
            "NO_COLOR": "1",
        ]
        if let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] {
            environment["DEVELOPER_DIR"] = developer
        }
        // Les chemins du dossier temporaire sont retirés des messages : on garde « main.c:3 ».
        let prefixes = Set([scratch.path + "/", SystemSandbox.realPath(scratch.path) + "/"]).sorted { $0.count > $1.count }
        let budget = OutputBudget(limit: maxOutputBytes)

        for step in steps {
            guard !job.isCancelled else {
                continuation.yield(.finished(.cancelled))
                return
            }
            var executable = step.executable
            var arguments = step.arguments
            if step.runsUserCode, request.sandboxed, step.sandboxable,
               let wrapped = SystemSandbox.wrap(executable: executable, arguments: arguments, writable: [scratch]) {
                (executable, arguments) = wrapped
            }

            let started = ContinuousClock.now
            let result: StepResult
            do {
                result = try runStep(
                    executable: executable, arguments: arguments, environment: environment,
                    workingDirectory: request.workingDirectory.path,
                    timeout: step.runsUserCode ? request.timeout : max(compileTimeout, request.timeout),
                    job: job, budget: budget, prefixes: prefixes, continuation: continuation
                )
            } catch {
                continuation.yield(.finished(.failedToStart(String(describing: error))))
                return
            }

            if step.runsUserCode {
                let elapsed = ContinuousClock.now - started
                let milliseconds = Double(elapsed.components.seconds) * 1000
                    + Double(elapsed.components.attoseconds) / 1e15
                continuation.yield(.message(.done(durationMilliseconds: milliseconds)))
            }

            switch result.exit {
            case .exited(0):
                continue
            case .exited:
                let diagnostics = CodeDiagnostics.parse(result.stderr, fileName: fileName)
                if step.runsUserCode {
                    if let error = diagnostics.first(where: { $0.severity == .error }) {
                        continuation.yield(.message(.exception(RuntimeException(
                            name: error.name ?? request.language.displayName,
                            message: error.message, line: error.line, traceback: result.stderr
                        ))))
                    }
                } else {
                    let error = diagnostics.first { $0.severity == .error }
                    let fallback = result.stderr.split(separator: "\n").first.map(String.init)
                        ?? String(localized: "La compilation a échoué", bundle: .module)
                    continuation.yield(.message(.syntaxError(SourceError(
                        line: error?.line, column: error?.column, message: error?.message ?? fallback
                    ))))
                }
                continuation.yield(.finished(result.exit))
                return
            default:
                continuation.yield(.finished(result.exit))
                return
            }
        }
        continuation.yield(.finished(.exited(0)))
    }

    private struct StepResult {
        var exit: PythonExit
        /// Erreurs de l'étape (limitées), pour en tirer les diagnostics.
        var stderr: String
    }

    /// Lance une commande, relaie ses sorties et attend sa fin.
    private func runStep(
        executable: String, arguments: [String], environment: [String: String], workingDirectory: String,
        timeout: Duration, job: CodeJob, budget: OutputBudget, prefixes: [String],
        continuation: AsyncStream<PythonRunEvent>.Continuation
    ) throws -> StepResult {
        let directory = FileManager.default.fileExists(atPath: workingDirectory)
            ? workingDirectory : FileManager.default.temporaryDirectory.path
        let process = try ProcessSpawner.spawn(
            executable: executable, arguments: arguments, environment: environment, workingDirectory: directory
        )
        job.attach(pid: process.pid)
        let collected = OSAllocatedUnfairLock(initialState: "")

        let readers = DispatchGroup()
        func relay(_ fd: Int32, isError: Bool) {
            readers.enter()
            Thread.detachNewThread {
                var decoder = UTF8ChunkDecoder()
                readChunks(fd) { bytes in
                    guard budget.consume(bytes.count) else {
                        job.terminate(reason: .outputLimitExceeded)
                        return
                    }
                    var text = decoder.decode(bytes)
                    for prefix in prefixes { text = text.replacingOccurrences(of: prefix, with: "") }
                    guard !text.isEmpty else { return }
                    if isError {
                        let chunk = text
                        collected.withLock { if $0.utf8.count < 200_000 { $0 += chunk } }
                        continuation.yield(.stderr(text))
                    } else {
                        continuation.yield(.stdout(text))
                    }
                }
                readers.leave()
            }
        }
        relay(process.stdout, isError: false)
        relay(process.stderr, isError: true)
        readers.enter()
        Thread.detachNewThread {
            readChunks(process.proto) { _ in }
            readers.leave()
        }

        let watchdog = Task.detached {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { job.terminate(reason: .timedOut) }
        }
        readers.wait()
        var status: Int32 = 0
        while waitpid(process.pid, &status, 0) == -1 && errno == EINTR {}
        watchdog.cancel()
        ProcessSpawner.killGroup(process.pid)
        job.detach()

        let exit: PythonExit
        if let reason = job.terminationReason {
            exit = reason
        } else if status & 0x7F == 0 {
            exit = .exited((status >> 8) & 0xFF)
        } else {
            exit = .signaled(status & 0x7F)
        }
        return StepResult(exit: exit, stderr: collected.withLock { $0 })
    }

    static func missingToolMessage(_ language: CodeLanguage) -> String {
        let hint = language.installHint
        if hint.isEmpty {
            return String(localized: "Outil introuvable pour \(language.displayName)", bundle: .module)
        }
        return String(localized: "\(language.displayName) n'est pas installé. Dans le Terminal : \(hint)", bundle: .module)
    }
}

/// État d'une exécution en plusieurs étapes : processus courant et raison d'arrêt.
private final class CodeJob: Sendable {
    private struct State {
        var pid: pid_t?
        var reason: PythonExit?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func attach(pid: pid_t) {
        let killNow = state.withLock { state -> Bool in
            state.pid = pid
            return state.reason != nil
        }
        if killNow { ProcessSpawner.killGroup(pid) }
    }

    func detach() { state.withLock { $0.pid = nil } }

    func cancel() { terminate(reason: .cancelled) }

    /// Tue le processus courant ; seule la première raison est retenue.
    func terminate(reason: PythonExit) {
        let pid = state.withLock { state -> pid_t? in
            if state.reason == nil { state.reason = reason }
            return state.pid
        }
        if let pid { ProcessSpawner.killGroup(pid) }
    }

    var isCancelled: Bool { state.withLock { $0.reason != nil } }
    var terminationReason: PythonExit? { state.withLock { $0.reason } }
}

// MARK: - Diagnostics

/// Erreur ou avertissement lu dans la sortie d'un compilateur ou d'un interpréteur.
public struct CodeDiagnostic: Sendable, Equatable {
    public enum Severity: Sendable, Equatable { case error, warning }
    public var severity: Severity
    public var line: Int?
    public var column: Int?
    public var message: String
    /// Type d'erreur quand il est connu (`TypeError`, `NullPointerException`…).
    public var name: String?

    public init(severity: Severity, line: Int?, column: Int? = nil, message: String, name: String? = nil) {
        self.severity = severity
        self.line = line
        self.column = column
        self.message = message
        self.name = name
    }
}

/// Lit les erreurs des compilateurs et interpréteurs courants :
/// clang/swiftc/go/javac (`main.c:3:5: error: …`), rustc (`error: …` puis `--> main.rs:3:5`),
/// Node/Java (ligne d'exception + position), Ruby, Perl, PHP, Lua, Bash.
public enum CodeDiagnostics {
    public static func parse(_ text: String, fileName: String) -> [CodeDiagnostic] {
        let name = NSRegularExpression.escapedPattern(for: fileName)
        let start = #"(?:^|[\s/(\\'"])"#
        let location = regex(start + name + #":(\d+)(?::(\d+))?(?::\s*(?:(fatal error|error|warning|note|remark)(?:\[[\w-]+\])?:\s*)?(.*))?$"#)
        let bash = regex(start + name + #": line (\d+): (.*)$"#)
        let perl = regex(#"^(.*) at \S*"# + name + #" line (\d+)\.?$"#)
        let php = regex(#"^(?:PHP )?(.*?) in \S*"# + name + #" on line (\d+)$"#)
        let rustHeader = regex(#"^(error|warning)(?:\[\w+\])?: (.*)$"#)
        let rustArrow = regex(#"^\s*--> \S*"# + name + #":(\d+):(\d+)"#)
        let exceptionLine = regex(#"^\s*(?:Uncaught\s+|Exception in thread "[^"]*"\s+)?([A-Za-z_$][\w.$]*(?:Error|Exception))(?::\s*(.*))?$"#)

        var diagnostics: [CodeDiagnostic] = []
        var pendingRust: (CodeDiagnostic.Severity, String)?
        var pendingException: (name: String, message: String)?

        func add(_ diagnostic: CodeDiagnostic) {
            if !diagnostics.contains(where: { $0.line == diagnostic.line && $0.message == diagnostic.message }) {
                diagnostics.append(diagnostic)
            }
        }

        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            if let m = match(bash, line) {
                add(CodeDiagnostic(severity: .error, line: Int(m[1]), message: m[2]))
                continue
            }
            if let m = match(rustHeader, line) {
                pendingRust = (m[1] == "warning" ? .warning : .error, m[2])
                continue
            }
            if let m = match(rustArrow, line) {
                if let (severity, message) = pendingRust {
                    add(CodeDiagnostic(severity: severity, line: Int(m[1]), column: Int(m[2]), message: message))
                    pendingRust = nil
                }
                continue
            }
            if let m = match(perl, line) {
                add(CodeDiagnostic(severity: .error, line: Int(m[2]), message: m[1]))
                continue
            }
            if let m = match(php, line) {
                add(CodeDiagnostic(severity: .error, line: Int(m[2]), message: m[1]))
                continue
            }
            if let m = match(location, line) {
                let kind = m[3]
                if kind == "note" || kind == "remark" { continue }
                let message = m[4].trimmingCharacters(in: .whitespaces)
                if message.isEmpty || message.hasPrefix(")") {
                    // Position seule (Node, pile Java) : utile seulement pour la première erreur.
                    if diagnostics.isEmpty {
                        add(CodeDiagnostic(
                            severity: .error, line: Int(m[1]), column: Int(m[2]),
                            message: pendingException?.message ?? "", name: pendingException?.name
                        ))
                        pendingException = nil
                    }
                    continue
                }
                add(CodeDiagnostic(
                    severity: kind == "warning" ? .warning : .error,
                    line: Int(m[1]), column: Int(m[2]), message: message
                ))
                continue
            }
            if let m = match(exceptionLine, line) {
                let exceptionName = (m[1].split(separator: ".").last).map(String.init) ?? m[1]
                if let index = diagnostics.firstIndex(where: { $0.message.isEmpty && $0.name == nil }) {
                    diagnostics[index].name = exceptionName
                    diagnostics[index].message = m[2].isEmpty ? exceptionName : m[2]
                } else if diagnostics.isEmpty, pendingException == nil {
                    pendingException = (exceptionName, m[2].isEmpty ? exceptionName : m[2])
                }
            }
        }
        if diagnostics.isEmpty, let pendingException {
            add(CodeDiagnostic(severity: .error, line: nil, message: pendingException.message, name: pendingException.name))
        }
        // Position seule sans message trouvé : on garde au moins la ligne.
        for index in diagnostics.indices where diagnostics[index].message.isEmpty {
            diagnostics[index].message = String(localized: "Erreur à l'exécution", bundle: .module)
        }
        return diagnostics
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    /// Groupes capturés (chaîne vide si absent), ou `nil` sans correspondance.
    private static func match(_ regex: NSRegularExpression?, _ line: String) -> [String]? {
        guard let regex,
              let result = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        return (0..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: line).map { String(line[$0]) } ?? ""
        }
    }
}
