public import Foundation

/// ruff : vérifie (lint) et met en forme le code Python.
///
/// Le binaire est cherché à côté du Python embarqué (`python/bin/ruff`, installé par
/// scripts/fetch-python.sh), sinon parmi ceux du Mac. Le code passe par l'entrée standard :
/// rien n'est écrit sur le disque, et la configuration du projet (pyproject.toml, ruff.toml)
/// s'applique grâce au chemin donné à `--stdin-filename`.
public struct RuffTool: Sendable {
    public enum Action: String, Sendable {
        /// `ruff format` : mise en forme du document.
        case format
        /// `ruff check --fix` : corrige ce qui peut l'être sans risque (imports inutiles, etc.).
        case fix
    }

    public let executable: URL

    public init(executable: URL) {
        self.executable = executable
    }

    /// ruff à côté de cet interpréteur Python, sinon celui du Mac. nil si introuvable.
    public static func locate(python: URL?, fileManager: FileManager = .default) -> RuffTool? {
        var candidates: [String] = []
        if let python { candidates.append(python.deletingLastPathComponent().appending(path: "ruff").path) }
        candidates += ["/opt/homebrew/bin/ruff", "/usr/local/bin/ruff"]
        return candidates
            .first { fileManager.isExecutableFile(atPath: $0) }
            .map { RuffTool(executable: URL(filePath: $0)) }
    }

    /// Problèmes trouvés dans ce code. Les erreurs de syntaxe sont laissées au serveur de langage.
    public func check(_ source: String, fileURL: URL) async -> [LSPDiagnostic]? {
        let arguments = ["check", "--no-cache", "--exit-zero", "--output-format", "json",
                         "--stdin-filename", fileURL.path, "-"]
        guard let output = await run(arguments, input: source, directory: fileURL.deletingLastPathComponent()),
              output.status == 0 else { return nil }
        return Self.diagnostics(fromJSON: output.stdout, source: source)
    }

    /// Code mis en forme ou corrigé, nil si ruff refuse (erreur de syntaxe) ou est introuvable.
    public func transform(_ source: String, fileURL: URL, action: Action) async -> String? {
        let arguments: [String]
        switch action {
        case .format:
            arguments = ["format", "--no-cache", "--stdin-filename", fileURL.path, "-"]
        case .fix:
            arguments = ["check", "--no-cache", "--fix", "--exit-zero", "--quiet",
                         "--stdin-filename", fileURL.path, "-"]
        }
        guard let output = await run(arguments, input: source, directory: fileURL.deletingLastPathComponent()),
              output.status == 0 else { return nil }
        return String(decoding: output.stdout, as: UTF8.self)
    }

    // MARK: Décodage

    /// Convertit la sortie `--output-format json` de ruff. Les lignes et colonnes de ruff
    /// commencent à 1 et comptent des caractères : elles deviennent des positions LSP
    /// (à partir de 0, en unités UTF-16).
    public static func diagnostics(fromJSON data: Data, source: String) -> [LSPDiagnostic] {
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return entries.compactMap { entry in
            let code = entry["code"] as? String
            guard code != "invalid-syntax", let message = entry["message"] as? String,
                  let start = position(entry["location"], lines: lines) else { return nil }
            var end = position(entry["end_location"], lines: lines) ?? start
            if (end.line, end.character) < (start.line, start.character) { end = start }
            let text = code.map { "\(message) (\($0))" } ?? message
            return LSPDiagnostic(range: LSPRange(start: start, end: end),
                                 severity: severity(code: code), message: text, source: "ruff")
        }
    }

    /// Noms inconnus et erreurs de syntaxe : vraies erreurs. Le reste : avertissements.
    static func severity(code: String?) -> LSPDiagnostic.Severity {
        guard let code else { return .warning }
        return code.hasPrefix("F82") || code.hasPrefix("E9") ? .error : .warning
    }

    private static func position(_ value: Any?, lines: [String]) -> LSPPosition? {
        guard let location = value as? [String: Any],
              let row = location["row"] as? Int, let column = location["column"] as? Int, row >= 1 else { return nil }
        let line = row - 1
        guard line < lines.count else {
            // Fin du fichier (ligne suivant la dernière).
            let last = max(0, lines.count - 1)
            return LSPPosition(line: last, character: lines.last.map { $0.utf16.count } ?? 0)
        }
        let scalars = lines[line].unicodeScalars
        let count = min(max(0, column - 1), scalars.count)
        let prefix = scalars.prefix(count)
        let character = prefix.reduce(0) { $0 + UTF16.width($1) }
        return LSPPosition(line: line, character: character)
    }

    // MARK: Processus

    private struct Output: Sendable {
        var status: Int32
        var stdout: Data
    }

    private func run(_ arguments: [String], input: String, directory: URL) async -> Output? {
        let executable = executable
        let box = ProcessBox()
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) { () -> Output? in
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                if FileManager.default.fileExists(atPath: directory.path) { process.currentDirectoryURL = directory }
                let stdin = Pipe(), stdout = Pipe()
                process.standardInput = stdin
                process.standardOutput = stdout
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return nil }
                box.set(process)
                let data = Data(input.utf8)
                // L'écriture se fait à part : une grosse entrée ne bloque pas la lecture.
                let writer = Thread {
                    try? stdin.fileHandleForWriting.write(contentsOf: data)
                    try? stdin.fileHandleForWriting.close()
                }
                writer.start()
                let result = stdout.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationReason == .exit else { return nil }
                return Output(status: process.terminationStatus, stdout: result)
            }.value
        } onCancel: {
            box.terminate()
        }
    }
}

/// Processus partagé avec le gestionnaire d'annulation.
private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func set(_ process: Process) {
        lock.lock(); defer { lock.unlock() }
        self.process = process
        if cancelled, process.isRunning { process.terminate() }
    }

    func terminate() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let process, process.isRunning { process.terminate() }
    }
}
