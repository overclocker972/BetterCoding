public import Foundation

/// Nature d'une modification, telle que Git la décrit (une lettre du format « porcelain »).
public enum GitChangeKind: String, Sendable, Hashable {
    case modified, added, deleted, renamed, copied, typeChanged, untracked, conflicted

    /// Lettre affichée dans l'explorateur (comme dans la plupart des éditeurs).
    public var letter: String {
        switch self {
        case .modified, .typeChanged: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        case .untracked: "U"
        case .conflicted: "!"
        }
    }

    init?(code: Character) {
        switch code {
        case "M": self = .modified
        case "A": self = .added
        case "D": self = .deleted
        case "R": self = .renamed
        case "C": self = .copied
        case "T": self = .typeChanged
        case "U": self = .conflicted
        default: return nil
        }
    }
}

/// Un fichier modifié dans le dépôt.
public struct GitFileChange: Sendable, Hashable, Identifiable {
    /// Chemin relatif à la racine du dépôt (séparateur « / »).
    public var path: String
    /// Ancien chemin d'un fichier renommé ou copié.
    public var originalPath: String?
    /// Changement enregistré dans l'index (prêt pour le commit), nil sinon.
    public var staged: GitChangeKind?
    /// Changement dans le dossier de travail, pas encore indexé, nil sinon.
    public var unstaged: GitChangeKind?

    public var id: String { path }

    public init(path: String, originalPath: String? = nil, staged: GitChangeKind? = nil, unstaged: GitChangeKind? = nil) {
        self.path = path
        self.originalPath = originalPath
        self.staged = staged
        self.unstaged = unstaged
    }

    public var isConflicted: Bool { staged == .conflicted || unstaged == .conflicted }
    public var isUntracked: Bool { unstaged == .untracked }

    /// Nature la plus parlante pour l'explorateur (le dossier de travail d'abord).
    public var displayKind: GitChangeKind { isConflicted ? .conflicted : (unstaged ?? staged ?? .modified) }

    /// Nom du fichier (dernier composant du chemin).
    public var fileName: String { path.split(separator: "/").last.map(String.init) ?? path }
}

/// État du dépôt à un instant donné.
public struct GitSnapshot: Sendable, Equatable {
    /// Branche courante (nil si HEAD est détaché).
    public var branch: String?
    /// Branche distante suivie (« origin/main »), s'il y en a une.
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    /// `false` dans un dépôt tout neuf, avant le premier commit.
    public var hasCommits = true
    public var changes: [GitFileChange] = []

    public init(branch: String? = nil, upstream: String? = nil, ahead: Int = 0, behind: Int = 0,
                hasCommits: Bool = true, changes: [GitFileChange] = []) {
        self.branch = branch
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.hasCommits = hasCommits
        self.changes = changes
    }

    /// Fichiers prêts pour le commit.
    public var staged: [GitFileChange] { changes.filter { $0.staged != nil && !$0.isConflicted } }
    /// Fichiers modifiés non indexés (conflits et fichiers nouveaux compris).
    public var unstaged: [GitFileChange] { changes.filter { $0.unstaged != nil || $0.isConflicted } }

    /// Lit la sortie de `git status --porcelain=v1 -z --branch`.
    public static func parse(porcelain data: Data) -> GitSnapshot {
        var snapshot = GitSnapshot()
        let fields = data.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self) }
        var index = 0
        while index < fields.count {
            let field = fields[index]
            index += 1
            if field.hasPrefix("## ") {
                snapshot.readBranchLine(String(field.dropFirst(3)))
                continue
            }
            let characters = Array(field)
            guard characters.count > 3, characters[2] == " " else { continue }
            let x = characters[0], y = characters[1]
            let path = String(characters[3...])
            if x == "!" { continue } // ignoré
            if x == "?" {
                snapshot.changes.append(GitFileChange(path: path, unstaged: .untracked))
                continue
            }
            var change = GitFileChange(path: path)
            if Self.isConflict(x, y) {
                change.staged = .conflicted
                change.unstaged = .conflicted
            } else {
                change.staged = GitChangeKind(code: x)
                change.unstaged = GitChangeKind(code: y)
            }
            // Renommage / copie : le champ suivant est l'ancien chemin.
            if x == "R" || x == "C" || y == "R" || y == "C", index < fields.count {
                change.originalPath = fields[index]
                index += 1
            }
            snapshot.changes.append(change)
        }
        snapshot.changes.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return snapshot
    }

    private static func isConflict(_ x: Character, _ y: Character) -> Bool {
        x == "U" || y == "U" || (x == "A" && y == "A") || (x == "D" && y == "D")
    }

    /// « main...origin/main [ahead 1, behind 2] », « No commits yet on main », « HEAD (no branch) ».
    private mutating func readBranchLine(_ line: String) {
        var rest = Substring(line)
        for prefix in ["No commits yet on ", "Initial commit on "] where rest.hasPrefix(prefix) {
            hasCommits = false
            rest = rest.dropFirst(prefix.count)
        }
        if rest.hasPrefix("HEAD (no branch)") {
            branch = nil
            return
        }
        var tracking: Substring = ""
        if let bracket = rest.range(of: " [") {
            tracking = rest[bracket.upperBound...].dropLast(rest.hasSuffix("]") ? 1 : 0)
            rest = rest[..<bracket.lowerBound]
        }
        if let dots = rest.range(of: "...") {
            branch = String(rest[..<dots.lowerBound])
            upstream = String(rest[dots.upperBound...])
        } else {
            branch = String(rest)
        }
        for part in tracking.split(separator: ",") {
            let words = part.split(separator: " ")
            guard words.count == 2, let count = Int(words[1]) else { continue }
            if words[0] == "ahead" { ahead = count }
            if words[0] == "behind" { behind = count }
        }
    }
}
