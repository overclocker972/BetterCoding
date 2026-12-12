import Foundation
import os

/// Langage exécutable autre que Python et HTML, déduit de l'extension du fichier.
public enum CodeLanguage: String, Sendable, CaseIterable {
    case javascript, typescript
    case swift, c, cpp, objectiveC
    case go, rust, java, kotlin
    case ruby, perl, php, lua, r, julia, dart, elixir, haskell
    case shell, zsh

    public init?(fileName: String) {
        let ext = (fileName as NSString).pathExtension
        switch ext.lowercased() {
        case "js", "mjs", "cjs": self = .javascript
        case "ts", "mts", "cts": self = .typescript
        case "swift": self = .swift
        case "c": self = .c
        case "cpp", "cc", "cxx", "c++": self = .cpp
        case "m": self = .objectiveC
        case "go": self = .go
        case "rs": self = .rust
        case "java": self = .java
        case "kt", "kts": self = .kotlin
        case "rb": self = .ruby
        case "pl": self = .perl
        case "php": self = .php
        case "lua": self = .lua
        case "r": self = .r
        case "jl": self = .julia
        case "dart": self = .dart
        case "ex", "exs": self = .elixir
        case "hs": self = .haskell
        case "sh", "bash", "command": self = .shell
        case "zsh": self = .zsh
        default: return nil
        }
    }

    /// Nom affiché.
    public var displayName: String {
        switch self {
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .swift: "Swift"
        case .c: "C"
        case .cpp: "C++"
        case .objectiveC: "Objective-C"
        case .go: "Go"
        case .rust: "Rust"
        case .java: "Java"
        case .kotlin: "Kotlin"
        case .ruby: "Ruby"
        case .perl: "Perl"
        case .php: "PHP"
        case .lua: "Lua"
        case .r: "R"
        case .julia: "Julia"
        case .dart: "Dart"
        case .elixir: "Elixir"
        case .haskell: "Haskell"
        case .shell: "Bash"
        case .zsh: "Zsh"
        }
    }

    /// `true` si le code passe par une compilation avant de tourner.
    public var isCompiled: Bool {
        switch self {
        case .swift, .c, .cpp, .objectiveC, .go, .rust, .kotlin, .haskell: true
        default: false
        }
    }

    /// Peut tourner à chaque frappe (mode Live) : rapide, et le programme lui-même
    /// ne lance pas de sous-processus (il peut donc tourner dans le bac à sable).
    /// Les scripts shell n'y ont jamais droit : ils ne tournent qu'avec ⌘R.
    public var supportsLive: Bool {
        switch self {
        case .javascript, .typescript, .ruby, .perl, .php, .lua, .c, .cpp, .objectiveC: true
        default: false
        }
    }

    /// Commande proposée quand l'outil manque.
    public var installHint: String {
        switch self {
        case .javascript, .typescript: "brew install node"
        case .swift, .c, .cpp, .objectiveC: "xcode-select --install"
        case .go: "brew install go"
        case .rust: "brew install rust"
        case .java: "brew install openjdk"
        case .kotlin: "brew install kotlin"
        case .ruby: "brew install ruby"
        case .perl: "brew install perl"
        case .php: "brew install php"
        case .lua: "brew install lua"
        case .r: "brew install r"
        case .julia: "brew install julia"
        case .dart: "brew install dart-sdk"
        case .elixir: "brew install elixir"
        case .haskell: "brew install ghc"
        case .shell, .zsh: ""
        }
    }
}

/// Une commande d'un plan d'exécution (compilation, puis exécution).
struct RunStep: Sendable, Equatable {
    var executable: String
    var arguments: [String]
    /// Étape qui lance le code de l'utilisateur (sinon : compilateur, outil de confiance).
    var runsUserCode: Bool
    /// Le programme tolère le bac à sable (pas de sous-processus).
    var sandboxable: Bool = true
}

extension CodeLanguage {
    /// Étapes pour exécuter `source` (déjà écrit dans `scratch`), ou `nil` si l'outil manque.
    func plan(source: URL, scratch: URL, workingDirectory: URL, tools: ToolchainLocator) -> [RunStep]? {
        let file = source.path
        let binary = scratch.appending(path: "program").path
        let include = ["-I", workingDirectory.path]
        func run(_ executable: String, _ arguments: [String], sandboxable: Bool = true) -> RunStep {
            RunStep(executable: executable, arguments: arguments, runsUserCode: true, sandboxable: sandboxable)
        }
        func compile(_ executable: String, _ arguments: [String]) -> RunStep {
            RunStep(executable: executable, arguments: arguments, runsUserCode: false)
        }
        let program = run(binary, [])

        switch self {
        case .javascript:
            if let node = tools.find("node") { return [run(node, [file])] }
            if let bun = tools.find("bun") { return [run(bun, ["run", file])] }
            if let deno = tools.find("deno") { return [run(deno, ["run", "--quiet", file], sandboxable: false)] }
            guard FileManager.default.isExecutableFile(atPath: ToolchainLocator.javaScriptCore) else { return nil }
            // jsc n'a pas d'objet `console` : un petit prélude le redirige vers print().
            let prelude = scratch.appending(path: "bc_console.js")
            try? Self.jscPrelude.write(to: prelude, atomically: true, encoding: .utf8)
            return [run(ToolchainLocator.javaScriptCore, [prelude.path, file])]
        case .typescript:
            if let bun = tools.find("bun") { return [run(bun, ["run", file])] }
            if let deno = tools.find("deno") { return [run(deno, ["run", "--quiet", file], sandboxable: false)] }
            if let node = tools.find("node") {
                return [run(node, ["--experimental-strip-types", "--disable-warning=ExperimentalWarning", file])]
            }
            return nil
        case .swift:
            guard tools.hasDeveloperTools else { return nil }
            return [compile("/usr/bin/swiftc", ["-o", binary, file]), program]
        case .c:
            guard tools.hasDeveloperTools else { return nil }
            return [compile("/usr/bin/clang", ["-std=c17", "-Wall", "-fno-color-diagnostics", "-o", binary, file, "-lm"] + include), program]
        case .cpp:
            guard tools.hasDeveloperTools else { return nil }
            return [compile("/usr/bin/clang++", ["-std=c++20", "-Wall", "-fno-color-diagnostics", "-o", binary, file] + include), program]
        case .objectiveC:
            guard tools.hasDeveloperTools else { return nil }
            return [compile("/usr/bin/clang", ["-fobjc-arc", "-fno-color-diagnostics", "-framework", "Foundation", "-o", binary, file] + include), program]
        case .go:
            guard let go = tools.find("go") else { return nil }
            return [compile(go, ["build", "-o", binary, file]), program]
        case .rust:
            guard let rustc = tools.find("rustc") else { return nil }
            return [compile(rustc, ["--edition", "2021", "--color", "never", "-o", binary, file]), program]
        case .java:
            guard tools.hasJava, let java = tools.javaExecutable else { return nil }
            // Lanceur « fichier source » (JDK 11+) : compile en mémoire puis exécute.
            return [run(java, [file], sandboxable: false)]
        case .kotlin:
            guard tools.hasJava, let kotlinc = tools.find("kotlinc"), let java = tools.javaExecutable else { return nil }
            let jar = scratch.appending(path: "program.jar").path
            return [compile(kotlinc, [file, "-include-runtime", "-d", jar]), run(java, ["-jar", jar], sandboxable: false)]
        case .haskell:
            guard let ghc = tools.find("ghc") else { return nil }
            return [compile(ghc, ["-outputdir", scratch.path, "-o", binary, file]), program]
        case .ruby: return tools.find("ruby").map { [run($0, [file])] }
        case .perl: return tools.find("perl").map { [run($0, [file])] }
        case .php: return tools.find("php").map { [run($0, [file])] }
        case .lua: return tools.find("lua").map { [run($0, [file])] }
        case .r: return tools.find("Rscript").map { [run($0, [file], sandboxable: false)] }
        case .julia: return tools.find("julia").map { [run($0, [file], sandboxable: false)] }
        case .dart: return tools.find("dart").map { [run($0, ["run", file], sandboxable: false)] }
        case .elixir: return tools.find("elixir").map { [run($0, [file], sandboxable: false)] }
        case .shell: return [run("/bin/bash", [file], sandboxable: false)]
        case .zsh: return [run("/bin/zsh", [file], sandboxable: false)]
        }
    }

    static let jscPrelude = """
    var console = (function () {
      function show(v) { if (typeof v === 'string') return v; try { var j = JSON.stringify(v); return j === undefined ? String(v) : j; } catch (e) { return String(v); } }
      function line(args) { return Array.prototype.map.call(args, show).join(' '); }
      return { log: function () { print(line(arguments)); }, info: function () { print(line(arguments)); },
               warn: function () { printErr(line(arguments)); }, error: function () { printErr(line(arguments)); } };
    })();
    """
}

/// Trouve les outils installés (node, go, rustc…) même quand l'app est lancée
/// depuis le Finder, avec un PATH réduit.
public final class ToolchainLocator: Sendable {
    public static let shared = ToolchainLocator()
    static let javaScriptCore = "/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc"

    /// Dossiers parcourus, dans l'ordre.
    public let searchPaths: [String]
    private let cache = OSAllocatedUnfairLock<[String: String?]>(initialState: [:])

    public init(searchPaths: [String]? = nil) {
        if let searchPaths {
            self.searchPaths = searchPaths
            return
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        paths += [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
            "\(home)/.cargo/bin", "\(home)/.bun/bin", "\(home)/.deno/bin", "\(home)/go/bin",
            "/usr/local/go/bin", "/opt/homebrew/opt/openjdk/bin", "\(home)/.local/bin",
            "\(home)/.ghcup/bin", "/Library/Frameworks/R.framework/Resources/bin",
        ]
        // nvm : la version de Node la plus récente.
        let nvm = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm) {
            let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            paths += sorted.prefix(1).map { "\(nvm)/\($0)/bin" }
        }
        var seen = Set<String>()
        self.searchPaths = paths.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Chemin de l'outil, ou `nil` s'il n'est pas installé.
    public func find(_ name: String) -> String? {
        if let cached = cache.withLock({ $0[name] }) { return cached }
        let found = searchPaths.lazy
            .map { ($0 as NSString).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        cache.withLock { $0[name] = .some(found) }
        return found
    }

    /// PATH donné aux programmes lancés.
    public var pathVariable: String { searchPaths.joined(separator: ":") }

    /// Outils de développement Apple (clang, swiftc) installés : sans eux,
    /// /usr/bin/clang ouvrirait une fenêtre d'installation.
    public var hasDeveloperTools: Bool {
        let manager = FileManager.default
        if manager.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/clang") { return true }
        if let developer = try? manager.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"),
           manager.fileExists(atPath: developer + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang") {
            return true
        }
        return manager.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang")
    }

    /// `java` à utiliser : celui de Homebrew s'il existe (non enregistré auprès de /usr/bin/java).
    var javaExecutable: String? {
        let brew = "/opt/homebrew/opt/openjdk/bin/java"
        return FileManager.default.isExecutableFile(atPath: brew) ? brew : find("java")
    }

    /// Un JDK est installé : sans lui, /usr/bin/java ne fait qu'ouvrir une alerte.
    public var hasJava: Bool {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser.path
        for folder in ["/Library/Java/JavaVirtualMachines", "\(home)/Library/Java/JavaVirtualMachines"] {
            if let entries = try? manager.contentsOfDirectory(atPath: folder), entries.contains(where: { $0.hasSuffix(".jdk") }) {
                return true
            }
        }
        return manager.isExecutableFile(atPath: "/opt/homebrew/opt/openjdk/bin/java")
    }
}
