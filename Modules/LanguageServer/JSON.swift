public import Foundation

/// Valeur JSON transportable entre fils (les messages du protocole LSP).
public enum JSON: Sendable, Equatable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    // MARK: Accès pratiques

    public subscript(key: String) -> JSON? {
        if case let .object(dictionary) = self { return dictionary[key] }
        return nil
    }

    public subscript(index: Int) -> JSON? {
        if case let .array(items) = self, items.indices.contains(index) { return items[index] }
        return nil
    }

    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        if case let .number(value) = self, value.rounded() == value, abs(value) < 9e15 { return Int(value) }
        return nil
    }

    public var arrayValue: [JSON]? {
        if case let .array(items) = self { return items }
        return nil
    }

    public var isNull: Bool { self == .null }

    // MARK: Conversion

    /// Objet Foundation équivalent (pour JSONSerialization).
    var foundationObject: Any {
        switch self {
        case .null: NSNull()
        case let .bool(value): value
        case let .number(value):
            if value.rounded() == value, abs(value) < 9e15 { Int(value) as Any } else { value as Any }
        case let .string(value): value
        case let .array(items): items.map(\.foundationObject)
        case let .object(dictionary): dictionary.mapValues(\.foundationObject)
        }
    }

    init(foundation object: Any) {
        switch object {
        case is NSNull:
            self = .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        case let string as String:
            self = .string(string)
        case let array as [Any]:
            self = .array(array.map(JSON.init(foundation:)))
        case let dictionary as [String: Any]:
            self = .object(dictionary.mapValues(JSON.init(foundation:)))
        default:
            self = .null
        }
    }

    /// Lit un document JSON (nil si invalide).
    public init?(data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        self.init(foundation: object)
    }

    /// Texte JSON compact.
    public func encoded() -> Data {
        (try? JSONSerialization.data(withJSONObject: foundationObject, options: [.fragmentsAllowed, .withoutEscapingSlashes]))
            ?? Data("null".utf8)
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
    public init(nilLiteral: ()) { self = .null }
}
