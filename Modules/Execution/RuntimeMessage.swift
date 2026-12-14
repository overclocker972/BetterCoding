import Foundation

/// Messages envoyés par le runtime Python sur le canal de protocole (JSON, une ligne par message).
public enum RuntimeMessage: Sendable, Equatable, Decodable {
    case syntaxError(SourceError)
    case exception(RuntimeException)
    case image(RenderedImage)
    case turtle(svg: String)
    case variables([VariableSnapshot])
    /// Valeurs affichées en bout de ligne dans l'éditeur (dernière valeur + nombre de passages).
    case inlineValues([InlineValue], truncated: Bool)
    case blocked(action: String, detail: String)
    case done(durationMilliseconds: Double)
    /// Débogueur : le programme est en pause sur une ligne.
    case paused(DebugPause)
    /// Programme interactif (pygame) : nouvelle image de l'écran du jeu.
    case frame(LiveFrame)
    case unknown(type: String)

    private enum CodingKeys: String, CodingKey {
        case type, line, column, message, name, traceback, format, data, source, svg, items, action, detail, truncated
        case function, stack, locals, globals, width, height
        case durationMs = "duration_ms"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "syntax_error":
            self = .syntaxError(SourceError(
                line: try c.decodeIfPresent(Int.self, forKey: .line),
                column: try c.decodeIfPresent(Int.self, forKey: .column),
                message: try c.decode(String.self, forKey: .message)
            ))
        case "exception":
            self = .exception(RuntimeException(
                name: try c.decode(String.self, forKey: .name),
                message: try c.decode(String.self, forKey: .message),
                line: try c.decodeIfPresent(Int.self, forKey: .line),
                traceback: try c.decodeIfPresent(String.self, forKey: .traceback) ?? ""
            ))
        case "image":
            self = .image(RenderedImage(
                format: try c.decode(String.self, forKey: .format),
                data: try c.decode(String.self, forKey: .data),
                source: try c.decodeIfPresent(String.self, forKey: .source) ?? ""
            ))
        case "turtle":
            self = .turtle(svg: try c.decode(String.self, forKey: .svg))
        case "variables":
            self = .variables(try c.decode([VariableSnapshot].self, forKey: .items))
        case "inline_values":
            self = .inlineValues(
                try c.decode([InlineValue].self, forKey: .items),
                truncated: try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
            )
        case "blocked":
            self = .blocked(
                action: try c.decode(String.self, forKey: .action),
                detail: try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
            )
        case "done":
            self = .done(durationMilliseconds: try c.decodeIfPresent(Double.self, forKey: .durationMs) ?? 0)
        case "paused":
            self = .paused(DebugPause(
                line: try c.decode(Int.self, forKey: .line),
                function: try c.decodeIfPresent(String.self, forKey: .function) ?? "<module>",
                stack: try c.decodeIfPresent([DebugFrame].self, forKey: .stack) ?? [],
                locals: try c.decodeIfPresent([VariableSnapshot].self, forKey: .locals) ?? [],
                globals: try c.decodeIfPresent([VariableSnapshot].self, forKey: .globals) ?? []
            ))
        case "frame":
            self = .frame(LiveFrame(
                format: try c.decode(String.self, forKey: .format),
                data: try c.decode(String.self, forKey: .data),
                width: try c.decode(Int.self, forKey: .width),
                height: try c.decode(Int.self, forKey: .height)
            ))
        default:
            self = .unknown(type: type)
        }
    }
}

/// Erreur de syntaxe localisée dans le code.
public struct SourceError: Sendable, Equatable {
    public var line: Int?
    public var column: Int?
    public var message: String
    public init(line: Int?, column: Int?, message: String) {
        self.line = line
        self.column = column
        self.message = message
    }
}

/// Exception levée pendant l'exécution.
public struct RuntimeException: Sendable, Equatable {
    public var name: String
    public var message: String
    public var line: Int?
    public var traceback: String
}

/// Image produite par le code (figure matplotlib…). `data` = SVG texte ou PNG base64.
public struct RenderedImage: Sendable, Equatable {
    public var format: String
    public var data: String
    public var source: String
}

/// Valeur d'une variable globale à la fin de l'exécution.
public struct VariableSnapshot: Sendable, Equatable, Decodable, Identifiable {
    public var name: String
    public var type: String
    public var repr: String
    /// Contenu en tableau (DataFrame, Series, ndarray, liste de lignes), s'il y en a un.
    public var table: DataTable?
    public var id: String { name }

    public init(name: String, type: String, repr: String, table: DataTable? = nil) {
        self.name = name
        self.type = type
        self.repr = repr
        self.table = table
    }
}

/// Aperçu d'une variable en tableau : les premières lignes (cellules en texte) et la taille réelle.
public struct DataTable: Sendable, Equatable, Decodable {
    public enum Kind: String, Sendable, Decodable {
        case number, text, bool, date

        public init(from decoder: any Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .text
        }
    }

    public var columns: [String]
    public var kinds: [Kind]
    /// Étiquettes des lignes (index pandas / numpy), `nil` pour une simple liste.
    public var index: [String]?
    public var rows: [[String]]
    public var totalRows: Int
    public var totalColumns: Int

    public init(columns: [String], kinds: [Kind]? = nil, index: [String]? = nil, rows: [[String]],
                totalRows: Int? = nil, totalColumns: Int? = nil) {
        self.columns = columns
        self.kinds = kinds ?? Array(repeating: .text, count: columns.count)
        self.index = index
        self.rows = rows
        self.totalRows = totalRows ?? rows.count
        self.totalColumns = totalColumns ?? columns.count
    }

    private enum CodingKeys: String, CodingKey {
        case columns, kinds, index, rows
        case totalRows = "total_rows"
        case totalColumns = "total_columns"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        columns = try c.decode([String].self, forKey: .columns)
        let kinds = try c.decodeIfPresent([Kind].self, forKey: .kinds) ?? []
        self.kinds = (0..<columns.count).map { $0 < kinds.count ? kinds[$0] : .text }
        index = try c.decodeIfPresent([String].self, forKey: .index)
        rows = try c.decode([[String]].self, forKey: .rows)
        totalRows = try c.decodeIfPresent(Int.self, forKey: .totalRows) ?? rows.count
        totalColumns = try c.decodeIfPresent(Int.self, forKey: .totalColumns) ?? columns.count
    }

    /// Le tableau ne montre qu'une partie des données.
    public var isTruncated: Bool { totalRows > rows.count || totalColumns > columns.count }

    /// Taille lisible : « 3 × 4 ».
    public var shapeText: String { "\(totalRows) × \(totalColumns)" }

    public func kind(of column: Int) -> Kind { column < kinds.count ? kinds[column] : .text }

    /// Cellule (vide si la ligne est plus courte que les colonnes).
    public func cell(_ row: Int, _ column: Int) -> String {
        let values = rows[row]
        return column < values.count ? values[column] : ""
    }

    /// Statistiques d'une colonne numérique (les cellules vides, `nan` et non numériques sont comptées à part).
    public struct ColumnStats: Sendable, Equatable {
        public var count: Int
        public var missing: Int
        public var min: Double
        public var max: Double
        public var mean: Double
    }

    public func stats(column: Int) -> ColumnStats? {
        guard kind(of: column) == .number else { return nil }
        var values: [Double] = []
        var missing = 0
        for row in rows.indices {
            let text = cell(row, column).trimmingCharacters(in: .whitespaces)
            if let value = Double(text), value.isFinite {
                values.append(value)
            } else {
                missing += 1
            }
        }
        guard let low = values.min(), let high = values.max() else { return nil }
        return ColumnStats(count: values.count, missing: missing, min: low, max: high,
                           mean: values.reduce(0, +) / Double(values.count))
    }

    /// Ordre des lignes trié selon une colonne (numérique si la colonne l'est ; vides à la fin).
    public func sortedRowIndices(by column: Int, ascending: Bool) -> [Int] {
        let numeric = kind(of: column) == .number
        return rows.indices.sorted { a, b in
            let x = cell(a, column), y = cell(b, column)
            if x.isEmpty != y.isEmpty { return y.isEmpty }
            if numeric, let u = Double(x), let v = Double(y), u != v { return ascending ? u < v : u > v }
            let order = x.localizedStandardCompare(y)
            if order == .orderedSame { return a < b }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    /// Lignes contenant `query` (insensible à la casse) dans une cellule ou l'index.
    public func rowIndices(matching query: String) -> [Int] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return Array(rows.indices) }
        return rows.indices.filter { row in
            if let index, row < index.count, index[row].localizedCaseInsensitiveContains(needle) { return true }
            return rows[row].contains { $0.localizedCaseInsensitiveContains(needle) }
        }
    }

    /// Export CSV (RFC 4180) des lignes données, avec l'index en première colonne s'il existe.
    public func csv(rows selection: [Int]? = nil) -> String {
        func field(_ text: String) -> String {
            guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var lines: [String] = []
        lines.append(((index != nil ? [""] : []) + columns).map(field).joined(separator: ","))
        for row in selection ?? Array(rows.indices) {
            var fields = (0..<columns.count).map { cell(row, $0) }
            if let index { fields.insert(row < index.count ? index[row] : "", at: 0) }
            lines.append(fields.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Valeur affichée à la fin d'une ligne de code (ex. `x = 42`, exécutée `hits` fois).
public struct InlineValue: Sendable, Equatable, Decodable, Hashable {
    /// Ligne (1 = première ligne du fichier).
    public var line: Int
    public var text: String
    public var hits: Int
    public init(line: Int, text: String, hits: Int) {
        self.line = line
        self.text = text
        self.hits = hits
    }
}

/// Arrêt du débogueur sur une ligne.
public struct DebugPause: Sendable, Equatable {
    /// Ligne (1 = première ligne du fichier).
    public var line: Int
    public var function: String
    /// Pile d'appels, cadre courant en premier.
    public var stack: [DebugFrame]
    public var locals: [VariableSnapshot]
    /// Variables globales (vide au niveau du module : elles sont dans `locals`).
    public var globals: [VariableSnapshot]
    public init(line: Int, function: String, stack: [DebugFrame], locals: [VariableSnapshot], globals: [VariableSnapshot]) {
        self.line = line
        self.function = function
        self.stack = stack
        self.locals = locals
        self.globals = globals
    }
}

/// Un cadre de la pile d'appels.
public struct DebugFrame: Sendable, Equatable, Decodable, Hashable {
    public var name: String
    public var line: Int
    public init(name: String, line: Int) {
        self.name = name
        self.line = line
    }
}

/// Image de l'écran d'un jeu (JPEG en base64) et sa taille en pixels.
public struct LiveFrame: Sendable, Equatable {
    public var format: String
    public var data: String
    public var width: Int
    public var height: Int
    public init(format: String, data: String, width: Int, height: Int) {
        self.format = format
        self.data = data
        self.width = width
        self.height = height
    }
}
