public import Foundation

/// Un notebook Jupyter (`.ipynb`, format 4).
///
/// Le fichier est lu puis réécrit sans rien perdre : les métadonnées, les champs inconnus
/// et les sorties d'un type non géré sont gardés tels quels.
/// Les textes (`source`, sorties `stream`, données texte) peuvent être une chaîne ou une
/// liste de lignes dans le fichier ; ici ce sont toujours des chaînes. À l'écriture, ils
/// redeviennent des listes de lignes, comme le fait Jupyter.
public struct Notebook: Sendable, Equatable {
    public var cells: [NotebookCell]
    public var metadata: NotebookJSON
    public var nbformat: Int
    public var nbformatMinor: Int
    /// Champs du haut du fichier qu'on ne connaît pas.
    var extra: [String: NotebookJSON]

    public init(cells: [NotebookCell] = [], metadata: NotebookJSON = .object([:])) {
        self.cells = cells
        self.metadata = metadata
        nbformat = 4
        nbformatMinor = 5
        extra = [:]
    }

    /// Un notebook vide prêt pour Python, avec une cellule de code.
    public static func empty(language: String = "python") -> Notebook {
        Notebook(
            cells: [NotebookCell(kind: .code)],
            metadata: .object([
                "kernelspec": .object([
                    "display_name": .string("Python 3"),
                    "language": .string(language),
                    "name": .string("python3"),
                ]),
                "language_info": .object(["name": .string(language)]),
            ])
        )
    }

    public enum ParseError: Error, Equatable {
        /// Le fichier n'est pas du JSON valide.
        case invalidJSON
        /// Le JSON n'a pas la forme d'un notebook (pas de liste `cells`).
        case notANotebook
        /// Version du format trop ancienne (avant 4).
        case unsupportedFormat(Int)
    }

    /// Lit un notebook depuis le texte du fichier.
    public init(json text: String) throws(ParseError) {
        guard let data = text.data(using: .utf8),
              let root = try? JSONDecoder().decode(NotebookJSON.self, from: data)
        else { throw .invalidJSON }
        guard case .object(var fields) = root, case .array(let rawCells)? = fields["cells"] else {
            throw .notANotebook
        }
        let format = fields["nbformat"]?.intValue ?? 4
        guard format >= 4 else { throw .unsupportedFormat(format) }
        nbformat = format
        nbformatMinor = fields["nbformat_minor"]?.intValue ?? 0
        metadata = fields["metadata"] ?? .object([:])
        for key in ["cells", "nbformat", "nbformat_minor", "metadata"] { fields[key] = nil }
        extra = fields
        var seen = Set<String>()
        cells = rawCells.map { raw in
            var cell = NotebookCell(raw: raw)
            // Un id manquant ou en double reçoit un nouvel id.
            if cell.id.isEmpty || seen.contains(cell.id) { cell.id = NotebookCell.makeID() }
            seen.insert(cell.id)
            return cell
        }
    }

    /// Le texte du fichier `.ipynb` (JSON indenté, clés triées).
    public func jsonText() -> String {
        var fields = extra
        fields["cells"] = .array(cells.map { $0.json(withID: nbformatMinor >= 5) })
        fields["metadata"] = metadata
        fields["nbformat"] = .int(nbformat)
        fields["nbformat_minor"] = .int(nbformatMinor)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(NotebookJSON.object(fields)),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text + "\n"
    }

    /// Le langage du noyau (`python` si rien n'est indiqué).
    public var language: String {
        metadata["language_info"]?["name"]?.stringValue
            ?? metadata["kernelspec"]?["language"]?.stringValue
            ?? "python"
    }

    /// Indice de la cellule qui a cet id.
    public func index(of id: NotebookCell.ID) -> Int? {
        cells.firstIndex { $0.id == id }
    }

    /// Efface les sorties et les numéros d'exécution de toutes les cellules.
    public mutating func clearAllOutputs() {
        for index in cells.indices { cells[index].clearOutputs() }
    }
}

/// Une cellule de notebook.
public struct NotebookCell: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case code, markdown, raw
    }

    public var id: String
    public var kind: Kind
    public var source: String
    public var outputs: [NotebookOutput]
    public var executionCount: Int?
    public var metadata: NotebookJSON
    /// Pièces jointes des cellules markdown, gardées telles quelles.
    var attachments: NotebookJSON?
    var extra: [String: NotebookJSON]

    public init(kind: Kind, source: String = "", id: String = NotebookCell.makeID()) {
        self.id = id
        self.kind = kind
        self.source = source
        outputs = []
        executionCount = nil
        metadata = .object([:])
        attachments = nil
        extra = [:]
    }

    /// Un id court comme ceux de Jupyter (8 caractères hexadécimaux).
    public static func makeID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
    }

    public mutating func clearOutputs() {
        outputs = []
        executionCount = nil
    }

    init(raw: NotebookJSON) {
        var fields = raw.objectValue ?? [:]
        kind = fields["cell_type"]?.stringValue.flatMap(Kind.init(rawValue:)) ?? .raw
        id = fields["id"]?.stringValue ?? ""
        source = fields["source"]?.multilineText ?? ""
        metadata = fields["metadata"] ?? .object([:])
        executionCount = fields["execution_count"]?.intValue
        outputs = fields["outputs"]?.arrayValue?.map(NotebookOutput.init(raw:)) ?? []
        attachments = fields["attachments"]
        for key in ["cell_type", "id", "source", "metadata", "execution_count", "outputs", "attachments"] {
            fields[key] = nil
        }
        extra = fields
    }

    func json(withID: Bool) -> NotebookJSON {
        var fields = extra
        fields["cell_type"] = .string(kind.rawValue)
        if withID { fields["id"] = .string(id) }
        fields["source"] = .lines(source)
        fields["metadata"] = metadata
        if let attachments, kind != .code { fields["attachments"] = attachments }
        if kind == .code {
            fields["execution_count"] = executionCount.map(NotebookJSON.int) ?? .null
            fields["outputs"] = .array(outputs.map(\.json))
        }
        return .object(fields)
    }
}

/// Une sortie de cellule de code.
public struct NotebookOutput: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Texte écrit sur `stdout` ou `stderr`.
        case stream(name: String, text: String)
        /// Valeur de la dernière expression (`Out[n]`).
        case executeResult(data: [String: NotebookJSON], executionCount: Int?)
        /// Image ou autre affichage (`display(...)`, figures).
        case displayData(data: [String: NotebookJSON])
        /// Exception.
        case error(name: String, value: String, traceback: [String])
        /// Type de sortie inconnu, gardé tel quel.
        case other(NotebookJSON)
    }

    public var kind: Kind
    public var metadata: NotebookJSON

    public init(_ kind: Kind, metadata: NotebookJSON = .object([:])) {
        self.kind = kind
        self.metadata = metadata
    }

    public static func stream(_ name: String, _ text: String) -> NotebookOutput {
        NotebookOutput(.stream(name: name, text: text))
    }

    /// Les données d'affichage (`execute_result` ou `display_data`).
    public var data: [String: NotebookJSON]? {
        switch kind {
        case .executeResult(let data, _), .displayData(let data): data
        default: nil
        }
    }

    /// Le texte d'un type MIME (les listes de lignes sont recollées).
    public func text(for mime: String) -> String? {
        data?[mime]?.multilineText
    }

    /// Les octets d'une image PNG ou JPEG (base64 dans le fichier).
    public func imageData(for mime: String) -> Data? {
        guard let base64 = text(for: mime) else { return nil }
        return Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
    }

    /// Enlève les codes couleur ANSI (`ESC[31m`…) que Jupyter met dans les tracebacks.
    public static func strippingANSI(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var scalars = text.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            guard scalar == "\u{1B}" else {
                result.unicodeScalars.append(scalar)
                continue
            }
            // ESC [ paramètres… lettre finale
            guard let next = scalars.next() else { break }
            guard next == "[" else { continue }
            while let code = scalars.next() {
                if (0x40...0x7E).contains(code.value) { break }
            }
        }
        return result
    }

    /// Le texte lisible d'une erreur : traceback sans couleurs, ou « Nom: valeur ».
    public var errorText: String? {
        guard case .error(let name, let value, let traceback) = kind else { return nil }
        if traceback.isEmpty { return "\(name): \(value)" }
        return Self.strippingANSI(traceback.joined(separator: "\n"))
    }

    init(raw: NotebookJSON) {
        let fields = raw.objectValue ?? [:]
        metadata = fields["metadata"] ?? .object([:])
        switch fields["output_type"]?.stringValue {
        case "stream":
            kind = .stream(
                name: fields["name"]?.stringValue ?? "stdout",
                text: fields["text"]?.multilineText ?? ""
            )
        case "execute_result":
            kind = .executeResult(
                data: fields["data"]?.objectValue ?? [:],
                executionCount: fields["execution_count"]?.intValue
            )
        case "display_data":
            kind = .displayData(data: fields["data"]?.objectValue ?? [:])
        case "error":
            kind = .error(
                name: fields["ename"]?.stringValue ?? "",
                value: fields["evalue"]?.stringValue ?? "",
                traceback: fields["traceback"]?.arrayValue?.compactMap(\.stringValue) ?? []
            )
        default:
            kind = .other(raw)
        }
    }

    var json: NotebookJSON {
        switch kind {
        case .stream(let name, let text):
            return .object(["output_type": .string("stream"), "name": .string(name), "text": .lines(text)])
        case .executeResult(let data, let count):
            return .object([
                "output_type": .string("execute_result"),
                "data": .object(Self.storable(data)),
                "metadata": metadata,
                "execution_count": count.map(NotebookJSON.int) ?? .null,
            ])
        case .displayData(let data):
            return .object([
                "output_type": .string("display_data"),
                "data": .object(Self.storable(data)),
                "metadata": metadata,
            ])
        case .error(let name, let value, let traceback):
            return .object([
                "output_type": .string("error"),
                "ename": .string(name),
                "evalue": .string(value),
                "traceback": .array(traceback.map(NotebookJSON.string)),
            ])
        case .other(let raw):
            return raw
        }
    }

    /// Les textes multilignes (`text/…`, SVG) sont écrits en listes de lignes ;
    /// le base64 des images reste une chaîne.
    private static func storable(_ data: [String: NotebookJSON]) -> [String: NotebookJSON] {
        var result = data
        for (mime, value) in data where mime.hasPrefix("text/") || mime == "image/svg+xml" {
            if case .string(let text) = value, text.contains("\n") { result[mime] = .lines(text) }
        }
        return result
    }
}

/// Une valeur JSON quelconque, pour garder tout ce que le fichier contient.
public enum NotebookJSON: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([NotebookJSON])
    case object([String: NotebookJSON])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([NotebookJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: NotebookJSON].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Un texte découpé en lignes qui gardent leur `\n` (forme utilisée par Jupyter).
    public static func lines(_ text: String) -> NotebookJSON {
        var result: [NotebookJSON] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == "\n" || character == "\r\n" {
                result.append(.string(current))
                current = ""
            }
        }
        if !current.isEmpty { result.append(.string(current)) }
        return .array(result)
    }

    public subscript(key: String) -> NotebookJSON? {
        objectValue?[key]
    }

    public var stringValue: String? {
        if case .string(let value) = self { value } else { nil }
    }

    public var intValue: Int? {
        switch self {
        case .int(let value): value
        case .double(let value): Int(exactly: value)
        default: nil
        }
    }

    public var arrayValue: [NotebookJSON]? {
        if case .array(let value) = self { value } else { nil }
    }

    public var objectValue: [String: NotebookJSON]? {
        if case .object(let value) = self { value } else { nil }
    }

    /// Une chaîne, ou une liste de chaînes recollées.
    public var multilineText: String? {
        switch self {
        case .string(let value): value
        case .array(let parts): parts.compactMap(\.stringValue).joined()
        default: nil
        }
    }
}
