public import Foundation

/// Trouve l'interpréteur Python à utiliser.
///
/// Ordre : variable `BC_PYTHON`, Python embarqué dans l'app (Contents/Resources/python),
/// puis Pythons du système. Le Python embarqué (Python.framework) sera ajouté
/// avec le gestionnaire d'environnements ; en attendant, l'app utilise celui du Mac.
public enum PythonLocator {
    public static func defaultInterpreter(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        var candidates: [String] = []
        if let override = environment["BC_PYTHON"] { candidates.append(override) }
        if let bundled = Bundle.main.resourceURL?.appending(path: "python/bin/python3").path {
            candidates.append(bundled)
        }
        candidates += [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/Library/Frameworks/Python.framework/Versions/Current/bin/python3",
            "/usr/bin/python3",
        ]
        return candidates
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(filePath: $0) }
    }
}
