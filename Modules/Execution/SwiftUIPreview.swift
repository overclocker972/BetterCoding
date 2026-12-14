public import Foundation
import CryptoKit
import Darwin
import os

// MARK: - Réécriture de la source

/// Transforme un fichier SwiftUI de l'utilisateur en code compilable pour l'aperçu.
///
/// - chaque `#Preview { … }` devient une vue `struct __BCPreviewN: View` (les
///   `@Previewable` deviennent ses propriétés), sans passer par les macros d'Xcode ;
/// - `@main` est retiré (l'aperçu fournit son propre point d'entrée) ;
/// - sans `#Preview`, la vue affichée est `ContentView`, sinon la première `View` trouvée.
///
/// Le nombre de lignes ne change jamais : les erreurs du compilateur tombent
/// sur les bonnes lignes de l'éditeur.
public enum SwiftUIPreviewSource {
    public struct Rewritten: Sendable, Equatable {
        /// Code réécrit, prêt à compiler.
        public var source: String
        /// Vue affichée.
        public var rootType: String
        /// Nom de chaque `#Preview` (nil s'il n'en a pas), dans l'ordre du fichier.
        public var previewNames: [String?]
        /// Type généré pour chaque `#Preview`.
        public var previewTypes: [String]
    }

    /// Le code importe SwiftUI et contient une vue à afficher.
    public static func isPreviewable(_ text: String) -> Bool {
        guard text.range(of: #"\bimport\s+SwiftUI\b"#, options: .regularExpression) != nil else { return false }
        return rewrite(text) != nil
    }

    /// `nil` si aucune vue n'est trouvée.
    public static func rewrite(_ text: String, selecting index: Int = 0) -> Rewritten? {
        let bytes = Array(text.utf8)
        let kinds = classify(bytes)
        var edits: [(range: Range<Int>, text: [UInt8])] = []
        var names: [String?] = []
        var types: [String] = []

        func isCode(_ i: Int) -> Bool { i < bytes.count && kinds[i] == 1 }
        func matches(_ word: String, at i: Int) -> Bool {
            let w = Array(word.utf8)
            guard i + w.count <= bytes.count else { return false }
            for k in 0..<w.count where bytes[i + k] != w[k] || kinds[i + k] != 1 { return false }
            let after = i + w.count
            return after >= bytes.count || !isIdentifier(bytes[after])
        }
        func newlines(_ range: Range<Int>) -> Int { bytes[range].reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) } }
        func skipSpaces(_ i: Int) -> Int {
            var i = i
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) || kinds[i] == 2 { i += 1 }
            return i
        }
        /// Fermeture correspondante, en ne comptant que les caractères de code.
        func matching(_ open: Int, _ openByte: UInt8, _ closeByte: UInt8) -> Int? {
            var depth = 0
            var i = open
            while i < bytes.count {
                if kinds[i] == 1 {
                    if bytes[i] == openByte { depth += 1 }
                    else if bytes[i] == closeByte {
                        depth -= 1
                        if depth == 0 { return i }
                    }
                }
                i += 1
            }
            return nil
        }

        var i = 0
        while i < bytes.count {
            guard kinds[i] == 1 else { i += 1; continue }
            let before = i == 0 ? UInt8(0x20) : bytes[i - 1]
            if bytes[i] == UInt8(ascii: "@"), matches("@main", at: i), !isIdentifier(before) {
                edits.append((i..<(i + 5), Array("     ".utf8)))
                i += 5
                continue
            }
            guard bytes[i] == UInt8(ascii: "#"), matches("#Preview", at: i) else { i += 1; continue }
            var p = skipSpaces(i + 8)
            var name: String?
            if isCode(p), bytes[p] == UInt8(ascii: "(") {
                guard let close = matching(p, UInt8(ascii: "("), UInt8(ascii: ")")) else { i += 8; continue }
                let inner = skipSpaces(p + 1)
                if inner < close, bytes[inner] == UInt8(ascii: "\""), kinds[inner] == 0 {
                    var end = inner + 1
                    while end < close, !(bytes[end] == UInt8(ascii: "\"") && bytes[end - 1] != UInt8(ascii: "\\")) { end += 1 }
                    name = String(decoding: bytes[(inner + 1)..<end], as: UTF8.self)
                }
                p = skipSpaces(close + 1)
            }
            guard isCode(p), bytes[p] == UInt8(ascii: "{"),
                  let close = matching(p, UInt8(ascii: "{"), UInt8(ascii: "}")) else { i += 8; continue }

            // `@Previewable X` : X devient une propriété de la vue générée.
            var properties = ""
            var j = p + 1
            while j < close {
                if kinds[j] == 1, bytes[j] == UInt8(ascii: "@"), matches("@Previewable", at: j), !isIdentifier(bytes[j - 1]) {
                    var end = j + 12
                    while end < close, bytes[end] != 0x0A, kinds[end] != 2 { end += 1 }
                    var trimmed = end
                    while trimmed > j + 12, [0x20, 0x09, 0x0D, UInt8(ascii: ";")].contains(bytes[trimmed - 1]) { trimmed -= 1 }
                    let declaration = String(decoding: bytes[(j + 12)..<trimmed], as: UTF8.self)
                        .trimmingCharacters(in: .whitespaces)
                    if !declaration.isEmpty { properties += declaration + "; " }
                    edits.append((j..<trimmed, []))
                    j = end
                    continue
                }
                j += 1
            }

            let type = "__BCPreview\(types.count)"
            let header = "struct \(type): View { \(properties)var body: some View {"
                + String(repeating: "\n", count: newlines(i..<(p + 1)))
            edits.append((i..<(p + 1), Array(header.utf8)))
            edits.append((close..<(close + 1), Array("} }".utf8)))
            names.append(name)
            types.append(type)
            i = close + 1
        }

        var output = bytes
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            output.replaceSubrange(edit.range, with: edit.text)
        }
        let source = String(decoding: output, as: UTF8.self)

        if !types.isEmpty {
            let root = types[max(0, min(index, types.count - 1))]
            return Rewritten(source: source, rootType: root, previewNames: names, previewTypes: types)
        }
        guard let root = firstView(bytes: bytes, kinds: kinds) else { return nil }
        return Rewritten(source: source, rootType: root, previewNames: [], previewTypes: [])
    }

    /// `ContentView` s'il existe, sinon la première `struct … : View`.
    private static func firstView(bytes: [UInt8], kinds: [UInt8]) -> String? {
        // Texte masqué : commentaires et chaînes remplacés par des espaces.
        let masked = zip(bytes, kinds).map { byte, kind in kind == 1 || byte == 0x0A ? byte : 0x20 }
        let text = String(decoding: masked, as: UTF8.self)
        guard let regex = try? NSRegularExpression(pattern: #"\bstruct\s+([A-Za-z_]\w*)\s*:\s*([^{]*)\{"#) else { return nil }
        let nsText = text as NSString
        var views: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let name = nsText.substring(with: match.range(at: 1))
            let conformances = nsText.substring(with: match.range(at: 2))
            guard !name.hasPrefix("__BC"),
                  conformances.range(of: #"\bView\b"#, options: .regularExpression) != nil else { continue }
            views.append(name)
        }
        return views.contains("ContentView") ? "ContentView" : views.first
    }

    private static func isIdentifier(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "_") || (byte >= 0x30 && byte <= 0x39) || (byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A) || byte >= 0x80
    }

    /// Nature de chaque octet : 0 chaîne, 1 code, 2 commentaire.
    static func classify(_ bytes: [UInt8]) -> [UInt8] {
        var kinds = [UInt8](repeating: 1, count: bytes.count)
        let n = bytes.count
        let quote = UInt8(ascii: "\""), hash = UInt8(ascii: "#"), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")

        func mark(_ range: Range<Int>, _ kind: UInt8) {
            for k in range where k < n { kinds[k] = kind }
        }

        /// Code à partir de `start` ; avec `untilParen`, s'arrête sur la `)` qui ferme une interpolation.
        func scanCode(_ start: Int, untilParen: Bool) -> Int {
            var i = start
            var depth = 0
            while i < n {
                let c = bytes[i]
                if c == slash, i + 1 < n, bytes[i + 1] == slash {
                    var end = i
                    while end < n, bytes[end] != 0x0A { end += 1 }
                    mark(i..<end, 2)
                    i = end
                    continue
                }
                if c == slash, i + 1 < n, bytes[i + 1] == star {
                    var end = i + 2
                    var level = 1
                    while end < n, level > 0 {
                        if bytes[end] == slash, end + 1 < n, bytes[end + 1] == star { level += 1; end += 2 }
                        else if bytes[end] == star, end + 1 < n, bytes[end + 1] == slash { level -= 1; end += 2 }
                        else { end += 1 }
                    }
                    mark(i..<end, 2)
                    i = end
                    continue
                }
                if c == quote || c == hash {
                    var hashes = 0
                    while i + hashes < n, bytes[i + hashes] == hash { hashes += 1 }
                    let q = i + hashes
                    if q < n, bytes[q] == quote {
                        let multiline = q + 2 < n && bytes[q + 1] == quote && bytes[q + 2] == quote
                        let open = q + (multiline ? 3 : 1)
                        mark(i..<open, 0)
                        i = scanString(open, hashes: hashes, multiline: multiline)
                        continue
                    }
                }
                if untilParen {
                    if c == UInt8(ascii: "(") { depth += 1 }
                    else if c == UInt8(ascii: ")") {
                        if depth == 0 { return i }
                        depth -= 1
                    }
                }
                i += 1
            }
            return n
        }

        /// Contenu d'une chaîne ; renvoie l'indice qui suit sa fermeture.
        func scanString(_ start: Int, hashes: Int, multiline: Bool) -> Int {
            var i = start
            while i < n {
                let c = bytes[i]
                if c == UInt8(ascii: "\\") {
                    var k = i + 1
                    var count = 0
                    while k < n, bytes[k] == hash, count < hashes { k += 1; count += 1 }
                    if count == hashes {
                        if k < n, bytes[k] == UInt8(ascii: "(") {
                            mark(i..<(k + 1), 0)
                            let close = scanCode(k + 1, untilParen: true)
                            if close < n { kinds[close] = 0 }
                            i = close + 1
                            continue
                        }
                        mark(i..<min(n, k + 1), 0)
                        i = k + 1
                        continue
                    }
                }
                if c == 0x0A, !multiline { return i }
                if c == quote {
                    let quotes = multiline ? 3 : 1
                    var ok = i + quotes + hashes <= n
                    if ok {
                        for k in 0..<quotes where bytes[i + k] != quote { ok = false }
                        for k in 0..<hashes where bytes[i + quotes + k] != hash { ok = false }
                    }
                    if ok {
                        mark(i..<(i + quotes + hashes), 0)
                        return i + quotes + hashes
                    }
                }
                kinds[i] = 0
                i += 1
            }
            return n
        }

        _ = scanCode(0, untilParen: false)
        return kinds
    }
}

// MARK: - Compilation et lancement

/// Compile une vue SwiftUI avec `swiftc` et l'ouvre dans une vraie fenêtre sans bordure,
/// que l'app pose sur le panneau d'aperçu (mêmes messages que tkinter : `.place`,
/// `.visibility`, `.quit`). Le binaire est gardé en cache : relancer le même code est instantané.
public enum SwiftUIPreviewRunner {
    static let compileTimeout: Duration = .seconds(120)
    static let maxCachedBinaries = 10

    /// Lance l'aperçu. Abandonner le flux arrête la compilation ou ferme la fenêtre.
    public static func session(
        source text: String, fileName: String, selecting preview: Int = 0,
        workingDirectory: URL, sandboxed: Bool
    ) -> PythonInteractiveSession {
        let channel = DebugChannel()
        let events = AsyncStream<PythonRunEvent>(bufferingPolicy: .bufferingNewest(256)) { continuation in
            let job = CodeJob()
            continuation.onTermination = { _ in
                job.cancel()
                channel.close()
            }
            Thread.detachNewThread {
                run(text: text, fileName: fileName, preview: preview, workingDirectory: workingDirectory,
                    sandboxed: sandboxed, job: job, channel: channel, continuation: continuation)
            }
        }
        return PythonInteractiveSession(events: events, channel: channel)
    }

    private static func run(
        text: String, fileName: String, preview: Int, workingDirectory: URL, sandboxed: Bool,
        job: CodeJob, channel: DebugChannel, continuation: AsyncStream<PythonRunEvent>.Continuation
    ) {
        func fail(_ exit: PythonExit) {
            continuation.yield(.finished(exit))
            continuation.finish()
        }
        guard let rewritten = SwiftUIPreviewSource.rewrite(text, selecting: preview) else {
            continuation.yield(.message(.syntaxError(SourceError(line: nil, column: nil, message: noViewMessage))))
            return fail(.exited(1))
        }
        guard ToolchainLocator.shared.hasDeveloperTools,
              FileManager.default.isExecutableFile(atPath: "/usr/bin/swiftc") else {
            return fail(.failedToStart(String(
                localized: "L'aperçu SwiftUI a besoin des outils de développement d'Apple (installe Xcode).",
                bundle: .module
            )))
        }
        let scratch: URL
        do { scratch = try PythonRunner.makeScratch() } catch {
            return fail(.failedToStart(String(describing: error)))
        }
        defer { try? FileManager.default.removeItem(at: scratch) }

        var name = (fileName as NSString).lastPathComponent
        if !name.hasSuffix(".swift") || name == "main.swift" || name == hostFileName { name = "Preview.swift" }
        let host = hostSource(root: rewritten.rootType)
        let cached = cacheDirectory.appending(path: cacheKey(source: rewritten.source, host: host), directoryHint: .isDirectory)
        let binary = cached.appending(path: "preview")

        if FileManager.default.isExecutableFile(atPath: binary.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: cached.path)
        } else {
            do {
                try rewritten.source.write(to: scratch.appending(path: name), atomically: true, encoding: .utf8)
                try host.write(to: scratch.appending(path: hostFileName), atomically: true, encoding: .utf8)
            } catch {
                return fail(.failedToStart(String(describing: error)))
            }
            let output = scratch.appending(path: "preview")
            let result = compile(files: [name, hostFileName], output: output, scratch: scratch, job: job)
            if let reason = job.terminationReason { return fail(reason) }
            guard result.status == 0, FileManager.default.isExecutableFile(atPath: output.path) else {
                report(stderr: result.stderr, fileName: name, scratch: scratch, continuation: continuation)
                return fail(.exited(1))
            }
            try? FileManager.default.createDirectory(at: cached, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: binary)
            do { try FileManager.default.moveItem(at: output, to: binary) } catch {
                return fail(.failedToStart(String(describing: error)))
            }
            pruneCache()
        }
        if job.isCancelled { return fail(job.terminationReason ?? .cancelled) }
        launch(binary: binary, scratch: scratch, workingDirectory: workingDirectory, sandboxed: sandboxed,
               job: job, channel: channel, continuation: continuation)
    }

    // MARK: Compilation

    struct CompileResult {
        var status: Int32
        var stderr: String
    }

    /// Compile avec l'outil choisi par xcode-select ; si Xcode n'est pas utilisable
    /// (licence non acceptée, macros absentes), réessaie avec les Command Line Tools.
    private static func compile(files: [String], output: URL, scratch: URL, job: CodeJob) -> CompileResult {
        let arguments = ["-parse-as-library", "-Onone", "-suppress-warnings", "-module-name", "BCPreview",
                         "-o", output.path] + files
        var environment = baseEnvironment(scratch: scratch)
        let first = runTool("/usr/bin/swiftc", arguments, environment: environment, directory: scratch, job: job)
        let unusableXcode = first.status != 0 && (
            first.stderr.contains("agreed to the Xcode") || first.stderr.contains("license")
                || (first.stderr.contains("plugin for module") && first.stderr.contains("not found"))
        )
        let tools = "/Library/Developer/CommandLineTools"
        guard unusableXcode, !job.isCancelled, FileManager.default.fileExists(atPath: tools + "/usr/bin/swiftc") else {
            return first
        }
        environment["DEVELOPER_DIR"] = tools
        return runTool("/usr/bin/swiftc", arguments, environment: environment, directory: scratch, job: job)
    }

    private static func baseEnvironment(scratch: URL) -> [String: String] {
        [
            "PATH": ToolchainLocator.shared.pathVariable,
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "LANG": "en_US.UTF-8",
            "TMPDIR": scratch.path,
            "TERM": "dumb",
            "NO_COLOR": "1",
        ]
    }

    private static func runTool(
        _ executable: String, _ arguments: [String], environment: [String: String], directory: URL, job: CodeJob
    ) -> CompileResult {
        guard !job.isCancelled else { return CompileResult(status: -1, stderr: "") }
        let process: SpawnedProcess
        do {
            process = try ProcessSpawner.spawn(
                executable: executable, arguments: arguments, environment: environment, workingDirectory: directory.path
            )
        } catch {
            return CompileResult(status: -1, stderr: String(describing: error))
        }
        job.attach(pid: process.pid)
        let collected = OSAllocatedUnfairLock(initialState: Data())
        let readers = DispatchGroup()
        for (fd, keep) in [(process.stdout, false), (process.stderr, true), (process.proto, false)] {
            readers.enter()
            Thread.detachNewThread {
                readChunks(fd) { bytes in
                    guard keep else { return }
                    collected.withLock { if $0.count < 400_000 { $0.append(contentsOf: bytes) } }
                }
                readers.leave()
            }
        }
        let watchdog = Task.detached {
            try? await Task.sleep(for: compileTimeout)
            if !Task.isCancelled { job.terminate(reason: .timedOut) }
        }
        readers.wait()
        var status: Int32 = 0
        while waitpid(process.pid, &status, 0) == -1 && errno == EINTR {}
        watchdog.cancel()
        ProcessSpawner.killGroup(process.pid)
        job.detach()
        let code: Int32 = status & 0x7F == 0 ? (status >> 8) & 0xFF : 128 + (status & 0x7F)
        return CompileResult(status: code, stderr: String(decoding: collected.withLock { $0 }, as: UTF8.self))
    }

    /// Erreurs du compilateur : texte brut dans la console, première erreur du fichier dans l'éditeur.
    private static func report(
        stderr raw: String, fileName: String, scratch: URL,
        continuation: AsyncStream<PythonRunEvent>.Continuation
    ) {
        var text = raw
        for prefix in Set([scratch.path + "/", SystemSandbox.realPath(scratch.path) + "/"]).sorted(by: { $0.count > $1.count }) {
            text = text.replacingOccurrences(of: prefix, with: "")
        }
        if !text.isEmpty { continuation.yield(.stderr(text)) }

        let message: SourceError
        if text.contains("SwiftUIMacros") || text.contains("plugin for module") {
            message = SourceError(line: nil, column: nil, message: String(
                localized: "Les macros SwiftUI manquent : installe Xcode pour l'aperçu.", bundle: .module
            ))
        } else if let error = CodeDiagnostics.parse(text, fileName: fileName).first(where: { $0.severity == .error }) {
            message = SourceError(line: error.line, column: error.column, message: error.message)
        } else if CodeDiagnostics.parse(text, fileName: hostFileName).contains(where: { $0.severity == .error }) {
            message = SourceError(line: nil, column: nil, message: noViewMessage)
        } else {
            let line = text.split(separator: "\n").first { $0.contains("error") }.map(String.init)
            message = SourceError(line: nil, column: nil, message: line ?? String(
                localized: "La compilation SwiftUI a échoué.", bundle: .module
            ))
        }
        continuation.yield(.message(.syntaxError(message)))
    }

    private static var noViewMessage: String {
        String(localized: "Ajoute un #Preview { … } pour choisir la vue à afficher.", bundle: .module)
    }

    // MARK: Lancement

    private static func launch(
        binary: URL, scratch: URL, workingDirectory: URL, sandboxed: Bool,
        job: CodeJob, channel: DebugChannel, continuation: AsyncStream<PythonRunEvent>.Continuation
    ) {
        var executable = binary.path
        var arguments: [String] = []
        if sandboxed, let wrapped = SystemSandbox.wrap(executable: executable, arguments: [], writable: [scratch]) {
            (executable, arguments) = wrapped
        }
        let directory = FileManager.default.fileExists(atPath: workingDirectory.path) ? workingDirectory : scratch
        let process: SpawnedProcess
        do {
            process = try ProcessSpawner.spawn(
                executable: executable, arguments: arguments, environment: baseEnvironment(scratch: scratch),
                workingDirectory: directory.path, stdinPipe: true
            )
        } catch {
            continuation.yield(.finished(.failedToStart(String(describing: error))))
            continuation.finish()
            return
        }
        if let stdin = process.stdin { channel.attach(stdin) }
        channel.processID = process.pid
        job.attach(pid: process.pid)

        let budget = OutputBudget(limit: 8_000_000)
        let readers = DispatchGroup()
        for (fd, isError) in [(process.stdout, false), (process.stderr, true)] {
            readers.enter()
            Thread.detachNewThread {
                var decoder = UTF8ChunkDecoder()
                readChunks(fd) { bytes in
                    guard budget.consume(bytes.count) else {
                        job.terminate(reason: .outputLimitExceeded)
                        return
                    }
                    let text = decoder.decode(bytes)
                    guard !text.isEmpty else { return }
                    continuation.yield(isError ? .stderr(text) : .stdout(text))
                }
                readers.leave()
            }
        }
        readers.enter()
        Thread.detachNewThread {
            readChunks(process.proto) { _ in }
            readers.leave()
        }
        readers.wait()
        var status: Int32 = 0
        while waitpid(process.pid, &status, 0) == -1 && errno == EINTR {}
        channel.close()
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
        continuation.yield(.finished(exit))
        continuation.finish()
    }

    // MARK: Cache

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/swiftui", directoryHint: .isDirectory)
    }

    static func cacheKey(source: String, host: String) -> String {
        let digest = SHA256.hash(data: Data((source + "\u{0}" + host).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Garde les binaires les plus récents.
    private static func pruneCache() {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey]
        ), entries.count > maxCachedBinaries else { return }
        let sorted = entries.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for entry in sorted.dropFirst(maxCachedBinaries) { try? manager.removeItem(at: entry) }
    }

    // MARK: Hôte

    static let hostFileName = "__BCHost.swift"

    /// Point d'entrée : fenêtre sans bordure qui suit les ordres de l'app sur stdin.
    static func hostSource(root: String) -> String {
        """
        import SwiftUI
        import AppKit

        final class __BCPreviewWindow: NSWindow {
            override var canBecomeKey: Bool { true }
            override var canBecomeMain: Bool { true }
        }

        @MainActor
        final class __BCPreviewController: NSObject, NSApplicationDelegate {
            let window: __BCPreviewWindow
            var placed = false
            var visible = true
            var shown = false

            override init() {
                window = __BCPreviewWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                    styleMask: [.borderless], backing: .buffered, defer: false
                )
                super.init()
                window.isReleasedWhenClosed = false
                window.hidesOnDeactivate = false
                window.canHide = false
                window.level = .floating
                window.backgroundColor = .windowBackgroundColor
                window.hasShadow = false
                window.contentView = NSHostingView(
                    rootView: \(root)().frame(maxWidth: .infinity, maxHeight: .infinity)
                )
            }

            func handle(_ line: String) {
                guard let data = line.data(using: .utf8),
                      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let type = object["type"] as? String else { return }
                func number(_ key: String) -> CGFloat { CGFloat((object[key] as? NSNumber)?.doubleValue ?? 0) }
                switch type {
                case "place":
                    let screen = NSScreen.screens.first?.frame.height ?? 0
                    let width = max(1, number("w")), height = max(1, number("h"))
                    window.setFrame(NSRect(x: number("x"), y: screen - number("y") - height,
                                           width: width, height: height), display: true)
                    placed = true
                case "visibility":
                    visible = (object["visible"] as? Bool) ?? true
                case "quit":
                    exit(0)
                default:
                    return
                }
                update()
            }

            func update() {
                if placed && visible {
                    window.orderFront(nil)
                    if !shown {
                        shown = true
                        // Le clavier reste dans l'éditeur tant que l'utilisateur ne clique pas l'aperçu.
                        NSRunningApplication(processIdentifier: getppid())?.activate()
                    }
                } else {
                    window.orderOut(nil)
                }
            }
        }

        @main
        enum __BCPreviewHost {
            @MainActor static var controller: __BCPreviewController?

            @MainActor static func main() {
                let app = NSApplication.shared
                app.setActivationPolicy(.accessory)
                let controller = __BCPreviewController()
                Self.controller = controller
                app.delegate = controller
                Thread.detachNewThread {
                    while let line = readLine() {
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated { controller.handle(line) }
                        }
                    }
                    exit(0)
                }
                app.run()
            }
        }

        """
    }
}
