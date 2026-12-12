public import Foundation

/// Découpage des messages LSP : `Content-Length: N\r\n\r\n` suivi de N octets JSON.
public enum LSPFraming {
    public static func encode(_ message: JSON) -> Data {
        let body = message.encoded()
        var data = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}

/// Reconstitue les messages à partir des morceaux lus sur la sortie du serveur.
public struct LSPFrameDecoder: Sendable {
    private var buffer = Data()
    private static let separator = Data("\r\n\r\n".utf8)

    public init() {}

    /// Ajoute des octets reçus et renvoie les messages complets (les autres restent en attente).
    public mutating func append(_ data: Data) -> [JSON] {
        buffer.append(data)
        var messages: [JSON] = []
        while let headerEnd = buffer.range(of: Self.separator) {
            let header = String(decoding: buffer[buffer.startIndex..<headerEnd.lowerBound], as: UTF8.self)
            guard let length = Self.contentLength(in: header) else {
                // En-tête illisible : on l'abandonne pour ne pas bloquer le flux.
                buffer.removeSubrange(buffer.startIndex..<headerEnd.upperBound)
                continue
            }
            let bodyStart = headerEnd.upperBound
            guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { break }
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            if let message = JSON(data: Data(buffer[bodyStart..<bodyEnd])) {
                messages.append(message)
            }
            buffer.removeSubrange(buffer.startIndex..<bodyEnd)
        }
        // Réindexe à zéro pour garder des index simples.
        if buffer.startIndex != 0 { buffer = Data(buffer) }
        return messages
    }

    static func contentLength(in header: String) -> Int? {
        for line in header.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" else { continue }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}
