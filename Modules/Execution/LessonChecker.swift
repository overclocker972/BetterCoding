public import Foundation

/// Résultat de la vérification d'un exercice.
public struct LessonCheckResult: Sendable, Equatable {
    /// Résultat d'une vérification.
    public enum Outcome: Sendable, Equatable {
        case passed
        case failed
        /// L'expression elle-même a levé une erreur (ex. fonction absente).
        case error(String)
        /// Pas évaluée : le programme a planté, a dépassé le délai ou n'a pas pu être lancé.
        case notRun
    }

    /// Erreur levée par le code de l'élève.
    public struct ProgramError: Sendable, Equatable {
        public let message: String
        /// Ligne du code de l'élève (à partir de 1), si elle est connue.
        public let line: Int?

        public init(message: String, line: Int?) {
            self.message = message
            self.line = line
        }
    }

    /// Un résultat par vérification, dans le même ordre.
    public var outcomes: [Outcome]
    /// Texte affiché par le programme.
    public var output: String = ""
    public var error: ProgramError?
    /// Le programme a dépassé le délai (souvent une boucle infinie).
    public var timedOut = false
    /// Impossible de lancer Python (message lisible).
    public var failure: String?

    public init(outcomes: [Outcome], output: String = "", error: ProgramError? = nil,
                timedOut: Bool = false, failure: String? = nil) {
        self.outcomes = outcomes
        self.output = output
        self.error = error
        self.timedOut = timedOut
        self.failure = failure
    }

    public var passedCount: Int { outcomes.filter { $0 == .passed }.count }

    /// Exercice réussi : le programme a tourné et toutes les vérifications passent.
    public var allPassed: Bool {
        error == nil && !timedOut && failure == nil && outcomes.allSatisfy { $0 == .passed }
    }
}

/// Exécute le code d'un exercice dans un processus séparé, puis évalue les vérifications de la leçon.
public struct LessonChecker: Sendable {
    public let interpreter: URL
    /// Temps maximum laissé au programme et aux vérifications.
    public var timeout: Duration

    public init(interpreter: URL, timeout: Duration = .seconds(5)) {
        self.interpreter = interpreter
        self.timeout = timeout
    }

    static let marker = "\u{1E}BCLESSON "

    static var launcher: URL {
        PythonRunner.runtimeDirectory.appending(path: "bc_lesson.py")
    }

    /// Vérifie `source` avec les expressions `checks`.
    /// En mode sûr, le noyau interdit le réseau, les sous-processus et l'écriture hors d'un dossier temporaire.
    public func check(source: String, checks: [String], safeMode: Bool = true) async -> LessonCheckResult {
        var result = LessonCheckResult(outcomes: Array(repeating: .notRun, count: checks.count))
        let scratch: URL
        do {
            scratch = try PythonRunner.makeScratch()
            try source.write(to: scratch.appending(path: "exercise.py"), atomically: true, encoding: .utf8)
            try JSONEncoder().encode(checks).write(to: scratch.appending(path: "checks.json"))
        } catch {
            result.failure = error.localizedDescription
            return result
        }
        defer { try? FileManager.default.removeItem(at: scratch) }

        var executable = interpreter.path
        var arguments = ["-u", "-B", Self.launcher.path,
                         scratch.appending(path: "exercise.py").path, scratch.appending(path: "checks.json").path]
        if safeMode, let wrapped = SystemSandbox.wrap(
            executable: executable, arguments: arguments, writable: [scratch, PythonRunner.cacheDirectory]
        ) {
            (executable, arguments) = wrapped
        }
        let environment = [
            "TMPDIR": scratch.path,
            "PYTHONDONTWRITEBYTECODE": "1",
            "MPLBACKEND": "Agg",
            "MPLCONFIGDIR": PythonRunner.cacheDirectory.appending(path: "matplotlib").path,
        ]
        let lines = PythonPackages.run(URL(filePath: executable), arguments,
                                       environment: environment, directory: scratch)
        let limit = timeout

        let collected = await withTaskGroup(of: Collected?.self) { group in
            group.addTask {
                var collected = Collected()
                do {
                    for try await line in lines { collected.read(line) }
                } catch is CancellationError {
                    collected.failure = "Python a été arrêté."
                } catch PythonPackages.Failure.commandFailed(let code, let log) {
                    if !collected.done { collected.failure = "Python (\(code)) : \(log)" }
                } catch {
                    collected.failure = error.localizedDescription
                }
                return collected
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        guard let collected else {
            result.timedOut = true
            return result
        }
        result.output = collected.output
        result.error = collected.error
        result.failure = collected.done ? nil : (collected.failure ?? "Python s'est arrêté sans répondre.")
        for (index, outcome) in collected.outcomes where result.outcomes.indices.contains(index) {
            result.outcomes[index] = outcome
        }
        return result
    }

    /// Ce que le lanceur a renvoyé.
    struct Collected: Sendable {
        var outcomes: [Int: LessonCheckResult.Outcome] = [:]
        var output = ""
        var error: LessonCheckResult.ProgramError?
        var done = false
        var failure: String?

        mutating func read(_ line: String) {
            guard let range = line.range(of: LessonChecker.marker) else { return }
            struct Raw: Decodable {
                let e: String
                let index: Int?
                let passed: Bool?
                let error: String?
                let message: String?
                let line: Int?
                let output: String?
            }
            guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(line[range.upperBound...].utf8)) else { return }
            switch raw.e {
            case "check":
                guard let index = raw.index else { return }
                if let error = raw.error {
                    outcomes[index] = .error(error)
                } else {
                    outcomes[index] = raw.passed == true ? .passed : .failed
                }
            case "error":
                error = .init(message: raw.message ?? "Erreur", line: raw.line)
            case "done":
                output = raw.output ?? ""
                done = true
            default:
                break
            }
        }
    }
}
