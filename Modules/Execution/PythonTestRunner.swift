public import Foundation

/// Résultat d'un test pytest.
public struct TestResult: Sendable, Equatable, Identifiable, Decodable {
    public enum Outcome: String, Sendable, Decodable, CaseIterable {
        case passed, failed, error, skipped, xfailed, xpassed

        /// Échec à signaler (rouge).
        public var isFailure: Bool { self == .failed || self == .error }

        /// Gravité, pour garder le pire résultat d'un même test (ex. réussi puis erreur au démontage).
        var severity: Int {
            switch self {
            case .passed: 0
            case .xfailed: 1
            case .skipped: 2
            case .xpassed: 3
            case .failed: 4
            case .error: 5
            }
        }
    }

    /// Identifiant pytest (ex. `tests/test_calc.py::test_add[2-3]`).
    public let nodeID: String
    /// Fichier du test (chemin absolu).
    public let file: String?
    /// Ligne du test (à partir de 1).
    public let line: Int?
    public let outcome: Outcome
    /// Résumé (message d'assertion, raison d'un test ignoré).
    public let message: String
    /// Trace complète d'un échec.
    public let details: String
    /// Durée en secondes.
    public let duration: Double

    public var id: String { nodeID }

    /// Nom court du test (après le dernier `::`).
    public var name: String {
        nodeID.components(separatedBy: "::").dropFirst().joined(separator: "::").nonEmpty ?? nodeID
    }

    public init(nodeID: String, file: String?, line: Int?, outcome: Outcome,
                message: String = "", details: String = "", duration: Double = 0) {
        self.nodeID = nodeID
        self.file = file
        self.line = line
        self.outcome = outcome
        self.message = message
        self.details = details
        self.duration = duration
    }

    enum CodingKeys: String, CodingKey {
        case nodeID = "nodeid", file, line, outcome, message, details, duration
    }

    /// Fusionne deux rapports du même test : garde le plus grave.
    public func merged(with other: TestResult) -> TestResult {
        other.outcome.severity >= outcome.severity ? other : self
    }
}

/// Événements d'une exécution des tests, dans l'ordre d'arrivée.
public enum TestEvent: Sendable, Equatable {
    /// Ligne de texte de pytest.
    case output(String)
    /// Nombre de tests trouvés.
    case collected(Int)
    case result(TestResult)
    /// pytest n'est pas installé pour cet interpréteur.
    case pytestMissing
    /// Fin : code de sortie de pytest (0 tout réussi, 1 échecs, 5 aucun test…).
    case finished(Int32)
    /// Impossible de lancer ou d'achever (message lisible).
    case failed(String)
}

/// Lance pytest dans un processus séparé et diffuse les résultats au fil de l'eau.
public struct PythonTestRunner: Sendable {
    public let interpreter: URL

    public init(interpreter: URL) {
        self.interpreter = interpreter
    }

    static let marker = "\u{1E}BCTEST "

    static var launcher: URL {
        PythonRunner.runtimeDirectory.appending(path: "bc_pytest.py")
    }

    /// Lance les tests de `directory` (ou seulement `paths`, relatifs ou absolus).
    /// En mode sûr, le noyau interdit le réseau, les sous-processus et l'écriture hors d'un dossier temporaire.
    /// Abandonner le flux arrête pytest.
    public func run(in directory: URL, paths: [String] = [], extraPaths: [URL] = [],
                    safeMode: Bool = false) -> AsyncStream<TestEvent> {
        AsyncStream { continuation in
            let scratch: URL
            do {
                scratch = try PythonRunner.makeScratch()
            } catch {
                continuation.yield(.failed(error.localizedDescription))
                continuation.finish()
                return
            }
            var executable = interpreter.path
            var arguments = ["-u", "-B", Self.launcher.path] + paths
            if safeMode, let wrapped = SystemSandbox.wrap(
                executable: executable, arguments: arguments, writable: [scratch, PythonRunner.cacheDirectory]
            ) {
                (executable, arguments) = wrapped
            }
            let environment = [
                "BC_EXTRA_PATHS": extraPaths.map(\.path).joined(separator: ":"),
                "TMPDIR": scratch.path,
                "PYTHONDONTWRITEBYTECODE": "1",
                "MPLBACKEND": "Agg",
                "MPLCONFIGDIR": PythonRunner.cacheDirectory.appending(path: "matplotlib").path,
            ]
            let task = Task {
                var finished = false
                do {
                    for try await line in PythonPackages.run(
                        URL(filePath: executable), arguments, environment: environment, directory: directory
                    ) {
                        for event in Self.parse(line) {
                            if case .finished = event { finished = true }
                            continuation.yield(event)
                        }
                    }
                    if !finished { continuation.yield(.finished(0)) }
                } catch PythonPackages.Failure.commandFailed(let code, _) {
                    // pytest sort en erreur dès qu'un test échoue : c'est un résultat normal.
                    if !finished { continuation.yield(.finished(code)) }
                } catch is CancellationError {
                } catch {
                    continuation.yield(.failed(error.localizedDescription))
                }
                try? FileManager.default.removeItem(at: scratch)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Décode une ligne de sortie. Les caractères de progression de pytest (`.F s`)
    /// qui précèdent un événement sur la même ligne sont ignorés.
    static func parse(_ line: String) -> [TestEvent] {
        guard let range = line.range(of: marker) else { return [.output(line)] }
        let payload = Data(line[range.upperBound...].utf8)
        struct Raw: Decodable {
            let e: String
            let count: Int?
            let exit: Int32?
        }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: payload) else { return [] }
        switch raw.e {
        case "collected":
            return [.collected(raw.count ?? 0)]
        case "result":
            return (try? JSONDecoder().decode(TestResult.self, from: payload)).map { [.result($0)] } ?? []
        case "missing":
            return [.pytestMissing]
        case "done":
            return [.finished(raw.exit ?? 0)]
        default:
            return []
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
