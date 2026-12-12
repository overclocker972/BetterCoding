/// Différences ligne à ligne entre la version enregistrée (HEAD) et le texte de l'éditeur,
/// pour les marques colorées de la marge.
public struct LineChanges: Sendable, Equatable {
    /// Lignes ajoutées (indices à partir de 0, dans le texte actuel).
    public var added: [Range<Int>] = []
    /// Lignes modifiées (indices dans le texte actuel).
    public var modified: [Range<Int>] = []
    /// Lignes supprimées : indice de la ligne qui suit la suppression
    /// (égal au nombre de lignes si la suppression est à la fin).
    public var deleted: [Int] = []

    public init(added: [Range<Int>] = [], modified: [Range<Int>] = [], deleted: [Int] = []) {
        self.added = added
        self.modified = modified
        self.deleted = deleted
    }

    public var isEmpty: Bool { added.isEmpty && modified.isEmpty && deleted.isEmpty }

    public enum Mark: UInt8, Sendable { case none, added, modified }

    /// Marque de chaque ligne (tableau de `lineCount` éléments).
    public func marks(lineCount: Int) -> [Mark] {
        var marks = [Mark](repeating: .none, count: max(0, lineCount))
        for range in added { for line in range where line < marks.count { marks[line] = .added } }
        for range in modified { for line in range where line < marks.count { marks[line] = .modified } }
        return marks
    }

    /// Compare deux textes. Au-delà de `limit` lignes différentes, le bloc central
    /// est simplement marqué « modifié » (fichiers énormes réécrits).
    public static func compute(base: String, current: String, limit: Int = 4000) -> LineChanges {
        if base == current { return LineChanges() }
        if base.isEmpty {
            // Fichier nouveau : tout est ajouté.
            let count = current.split(separator: "\n", omittingEmptySubsequences: false).count
            return LineChanges(added: [0 ..< count])
        }
        let old = base.split(separator: "\n", omittingEmptySubsequences: false)
        let new = current.split(separator: "\n", omittingEmptySubsequences: false)

        // Début et fin communs : le diff ne porte que sur le milieu.
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let oldMiddle = old[prefix ..< old.count - suffix]
        let newMiddle = new[prefix ..< new.count - suffix]

        var result = LineChanges()
        if oldMiddle.isEmpty, newMiddle.isEmpty { return result }
        if oldMiddle.isEmpty {
            result.added = [prefix ..< prefix + newMiddle.count]
            return result
        }
        if newMiddle.isEmpty {
            result.deleted = [prefix]
            return result
        }
        if oldMiddle.count + newMiddle.count > limit {
            result.modified = [prefix ..< prefix + newMiddle.count]
            return result
        }

        let difference = Array(newMiddle).difference(from: Array(oldMiddle))
        var removed = [Bool](repeating: false, count: oldMiddle.count)
        var inserted = [Bool](repeating: false, count: newMiddle.count)
        for change in difference {
            switch change {
            case let .remove(offset, _, _): removed[offset] = true
            case let .insert(offset, _, _): inserted[offset] = true
            }
        }

        // Parcours simultané : entre deux lignes communes, les suppressions et
        // insertions forment un bloc (ajouté, supprimé ou modifié).
        var i = 0, j = 0
        while i < removed.count || j < inserted.count {
            let removing = i < removed.count && removed[i]
            let inserting = j < inserted.count && inserted[j]
            guard removing || inserting else {
                i += 1
                j += 1
                continue
            }
            var removedCount = 0
            while i < removed.count, removed[i] { i += 1; removedCount += 1 }
            let start = j
            while j < inserted.count, inserted[j] { j += 1 }
            let lines = (prefix + start) ..< (prefix + j)
            if lines.isEmpty {
                result.deleted.append(prefix + start)
            } else if removedCount == 0 {
                result.added.append(lines)
            } else {
                result.modified.append(lines)
            }
        }
        return result
    }
}
