import Foundation

/// Assemble les morceaux d'octets produits par le modèle en texte.
///
/// Un jeton peut couper un caractère UTF-8 en deux (accents, émojis) : les octets
/// incomplets sont gardés de côté jusqu'au jeton suivant, pour ne jamais afficher « � ».
public struct UTF8Accumulator: Sendable {
    public private(set) var text = ""
    private var pending: [UInt8] = []

    public init() {}

    /// Ajoute des octets et renvoie le texte complet obtenu jusqu'ici.
    @discardableResult
    public mutating func append(_ bytes: some Sequence<UInt8>) -> String {
        pending.append(contentsOf: bytes)
        let cut = pending.count - Self.incompleteTailLength(pending)
        if cut > 0 {
            text += String(decoding: pending[..<cut], as: UTF8.self)
            pending.removeFirst(cut)
        }
        return text
    }

    /// Termine : les octets restants sont décodés tels quels.
    @discardableResult
    public mutating func finish() -> String {
        if !pending.isEmpty {
            text += String(decoding: pending, as: UTF8.self)
            pending.removeAll()
        }
        return text
    }

    /// Nombre d'octets en fin de tableau qui commencent un caractère pas encore complet.
    static func incompleteTailLength(_ bytes: [UInt8]) -> Int {
        // On remonte au plus 3 octets pour trouver le début du dernier caractère.
        var index = bytes.count - 1
        var continuation = 0
        while index >= 0 && continuation < 4 {
            let byte = bytes[index]
            if byte & 0b1100_0000 == 0b1000_0000 {
                continuation += 1
                index -= 1
                continue
            }
            let expected: Int
            switch byte {
            case 0b1111_0000...: expected = 4
            case 0b1110_0000...: expected = 3
            case 0b1100_0000...: expected = 2
            default: expected = 1
            }
            let available = continuation + 1
            return available < expected ? available : 0
        }
        return 0
    }
}

/// Mise en forme de la conversation quand le modèle n'embarque pas de modèle de chat
/// reconnu : format ChatML, compris par la plupart des modèles récents.
public enum ChatMLFormatter {
    public static func format(system: String, user: String) -> String {
        var prompt = ""
        if !system.isEmpty {
            prompt += "<|im_start|>system\n\(system)<|im_end|>\n"
        }
        prompt += "<|im_start|>user\n\(user)<|im_end|>\n<|im_start|>assistant\n"
        return prompt
    }
}
