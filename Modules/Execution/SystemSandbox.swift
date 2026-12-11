import Foundation
import Darwin

/// Bac à sable du système (`sandbox-exec`) pour le mode sûr.
///
/// Seconde barrière, sous le blocage fait en Python par `runner.py` :
/// celle-ci est appliquée par le noyau, le code ne peut pas la contourner
/// (ctypes, modules natifs…). Interdit le réseau, les sous-processus et
/// toute écriture hors des dossiers donnés (dossier temporaire de l'exécution,
/// caches). La lecture reste permise (bibliothèques, fichiers du projet).
enum SystemSandbox {
    static let tool = "/usr/bin/sandbox-exec"

    /// Profil SBPL ; les dossiers inscriptibles arrivent en paramètres `W0`, `W1`…
    static func profile(writableCount: Int) -> String {
        let writable = (0..<writableCount).map { "(subpath (param \"W\($0)\"))" }.joined(separator: " ")
        return """
        (version 1)
        (allow default)
        (deny network*)
        (deny process-fork)
        (deny file-write*)
        (allow file-write* \(writable) (literal "/dev/null") (literal "/dev/dtracehelper") (literal "/dev/tty"))
        """
    }

    /// Commande enveloppée, ou `nil` si `sandbox-exec` est absent (on garde alors la barrière Python seule).
    static func wrap(executable: String, arguments: [String], writable: [URL]) -> (String, [String])? {
        guard FileManager.default.isExecutableFile(atPath: tool) else { return nil }
        var wrapped: [String] = []
        for (index, url) in writable.enumerated() {
            wrapped += ["-D", "W\(index)=\(realPath(url.path))"]
        }
        wrapped += ["-p", profile(writableCount: writable.count), executable]
        return (tool, wrapped + arguments)
    }

    /// Chemin réel (`/var/…` → `/private/var/…`) : le noyau compare les chemins résolus.
    static func realPath(_ path: String) -> String {
        guard let resolved = Darwin.realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
