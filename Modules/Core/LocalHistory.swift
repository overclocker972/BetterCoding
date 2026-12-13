public import Foundation
import CryptoKit

/// Historique local des fichiers : des copies datées, gardées sur le Mac, pour revenir
/// à une version d'avant (même sans Git, même après une modification de l'IA).
///
/// Chaque fichier a son dossier `<racine>/<empreinte du chemin>/` qui contient :
/// - `path.txt` : le chemin du fichier suivi ;
/// - une copie par version, nommée `<millisecondes>-<raison>.txt`.
///
/// Règles :
/// - pas de copie si le texte est identique à la dernière ;
/// - les enregistrements rapprochés (moins de `coalesceInterval`) mettent à jour
///   la dernière copie « enregistré » au lieu d'en créer une nouvelle ;
/// - au plus `maxEntries` copies par fichier, les plus anciennes partent d'abord ;
/// - les fichiers de plus de `maxBytes` ne sont pas copiés.
public struct LocalHistory: Sendable {
    /// Pourquoi une copie a été faite.
    public enum Reason: String, Sendable, CaseIterable {
        /// À l'ouverture du fichier.
        case opened
        /// Après un enregistrement.
        case saved
        /// Juste avant de restaurer une ancienne version.
        case beforeRestore
        /// Juste avant que l'IA n'écrive dans le fichier.
        case beforeAI
    }

    /// Une version gardée.
    public struct Entry: Identifiable, Hashable, Sendable {
        /// Fichier de la copie.
        public let file: URL
        /// Moment de la création de la copie.
        public let created: Date
        /// Dernier état gardé (diffère de `created` pour les enregistrements regroupés).
        public let date: Date
        public let reason: Reason
        public var id: URL { file }
    }

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/History", directoryHint: .isDirectory)
    }

    public let root: URL
    public var maxEntries: Int
    public var maxBytes: Int
    public var coalesceInterval: TimeInterval

    public init(
        root: URL = LocalHistory.defaultRoot,
        maxEntries: Int = 50,
        maxBytes: Int = 2_000_000,
        coalesceInterval: TimeInterval = 120
    ) {
        self.root = root
        self.maxEntries = max(1, maxEntries)
        self.maxBytes = maxBytes
        self.coalesceInterval = coalesceInterval
    }

    // MARK: Écriture

    /// Garde une copie de `text` pour `file`. Renvoie `true` si une copie a été écrite.
    @discardableResult
    public func record(_ text: String, for file: URL, reason: Reason, now: Date = .now) -> Bool {
        let data = Data(text.utf8)
        guard data.count <= maxBytes else { return false }
        let folder = folder(for: file)
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let pathFile = folder.appending(path: "path.txt")
            if !manager.fileExists(atPath: pathFile.path) {
                try Data(file.standardizedFileURL.path.utf8).write(to: pathFile, options: .atomic)
            }
            let latest = entries(in: folder).first
            if let latest, (try? Data(contentsOf: latest.file)) == data { return false }

            // Frappes rapprochées : la dernière copie « enregistré » est mise à jour.
            if let latest, reason == .saved, latest.reason == .saved,
               now.timeIntervalSince(latest.created) < coalesceInterval {
                try data.write(to: latest.file, options: .atomic)
                try manager.setAttributes([.modificationDate: now], ofItemAtPath: latest.file.path)
                return true
            }

            var millis = Int64((now.timeIntervalSince1970 * 1000).rounded())
            // Deux copies dans la même milliseconde : le nom reste unique et ordonné.
            if let latest {
                millis = max(millis, Int64((latest.created.timeIntervalSince1970 * 1000).rounded()) + 1)
            }
            let target = folder.appending(path: "\(millis)-\(reason.rawValue).txt")
            try data.write(to: target, options: .atomic)
            try manager.setAttributes([.modificationDate: now], ofItemAtPath: target.path)
            prune(folder)
            return true
        } catch {
            Log.app.error("Historique local : copie impossible : \(error.localizedDescription)")
            return false
        }
    }

    // MARK: Lecture

    /// Versions gardées pour `file`, la plus récente d'abord.
    public func entries(for file: URL) -> [Entry] {
        entries(in: folder(for: file))
    }

    /// Texte d'une version.
    public func text(of entry: Entry) -> String? {
        guard let data = try? Data(contentsOf: entry.file) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Nombre d'octets occupés par tout l'historique.
    public func totalSize() -> Int {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else { return 0 }
        var total = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += values?.fileSize ?? 0 }
        }
        return total
    }

    // MARK: Effacement

    /// Efface l'historique d'un fichier.
    public func clear(for file: URL) {
        try? FileManager.default.removeItem(at: folder(for: file))
    }

    /// Efface tout l'historique.
    public func clearAll() {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Interne

    func folder(for file: URL) -> URL {
        let digest = SHA256.hash(data: Data(file.standardizedFileURL.path.utf8))
        let name = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return root.appending(path: name, directoryHint: .isDirectory)
    }

    private func entries(in folder: URL) -> [Entry] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return [] }
        return urls.compactMap { url -> (Int64, Entry)? in
            let stem = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "txt", let dash = stem.firstIndex(of: "-"),
                  let millis = Int64(stem[..<dash]),
                  let reason = Reason(rawValue: String(stem[stem.index(after: dash)...]))
            else { return nil }
            let created = Date(timeIntervalSince1970: Double(millis) / 1000)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? created
            return (millis, Entry(file: url, created: created, date: max(created, modified), reason: reason))
        }
        .sorted { $0.0 > $1.0 }
        .map(\.1)
    }

    private func prune(_ folder: URL) {
        for entry in entries(in: folder).dropFirst(maxEntries) {
            try? FileManager.default.removeItem(at: entry.file)
        }
    }
}
