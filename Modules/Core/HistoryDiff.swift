import Foundation

/// Différences ligne à ligne entre deux textes, façon « diff unifié » :
/// lignes ajoutées, supprimées, et quelques lignes autour pour se repérer.
public enum HistoryDiff {
    public enum Kind: Sendable, Hashable {
        case same, added, removed
        /// Lignes identiques masquées (leur nombre).
        case skipped(Int)
    }

    public struct Row: Identifiable, Sendable, Hashable {
        public let id: Int
        public let kind: Kind
        public let text: String
        /// Numéro dans l'ancien texte (lignes identiques ou supprimées).
        public let oldLine: Int?
        /// Numéro dans le nouveau texte (lignes identiques ou ajoutées).
        public let newLine: Int?
    }

    public struct Result: Sendable {
        public let rows: [Row]
        public let added: Int
        public let removed: Int
        public var isEmpty: Bool { added == 0 && removed == 0 }
    }

    /// Compare `old` et `new`. Seules `context` lignes identiques sont gardées
    /// autour de chaque changement ; le reste devient une ligne « … ».
    public static func compute(old: String, new: String, context: Int = 3) -> Result {
        let a = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let b = new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let difference = b.difference(from: a)
        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, _, _): insertedOffsets.insert(offset)
            }
        }

        // Toutes les lignes dans l'ordre.
        var all: [(Kind, String, Int?, Int?)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removedOffsets.contains(i) {
                all.append((.removed, a[i], i + 1, nil)); i += 1
            } else if j < b.count, insertedOffsets.contains(j) {
                all.append((.added, b[j], nil, j + 1)); j += 1
            } else if i < a.count, j < b.count {
                all.append((.same, a[i], i + 1, j + 1)); i += 1; j += 1
            } else if i < a.count {
                all.append((.removed, a[i], i + 1, nil)); i += 1
            } else {
                all.append((.added, b[j], nil, j + 1)); j += 1
            }
        }

        // Lignes gardées : celles qui changent et leur voisinage.
        var keep = [Bool](repeating: false, count: all.count)
        for (index, line) in all.enumerated() where line.0 != .same {
            for k in max(0, index - context)...min(all.count - 1, index + context) { keep[k] = true }
        }
        var rows: [Row] = []
        var hidden = 0
        func flushHidden() {
            if hidden > 0 { rows.append(Row(id: rows.count, kind: .skipped(hidden), text: "", oldLine: nil, newLine: nil)) }
            hidden = 0
        }
        for (index, line) in all.enumerated() {
            if keep[index] {
                flushHidden()
                rows.append(Row(id: rows.count, kind: line.0, text: line.1, oldLine: line.2, newLine: line.3))
            } else {
                hidden += 1
            }
        }
        flushHidden()
        return Result(rows: rows, added: insertedOffsets.count, removed: removedOffsets.count)
    }
}
