/// HTML prêt pour l'aperçu, avec ses métadonnées.
public struct InstrumentedHTML: Sendable, Equatable {
    /// HTML dont chaque balise ouvrante porte `data-bc-line="N"` (ligne dans le code source).
    public var html: String
    /// Concaténation brute des balises <script> : si elle change, un rechargement complet
    /// est nécessaire (les scripts ne sont jamais rejoués par le DOM morphing).
    public var scriptSignature: String
}

/// Ajoute à chaque élément HTML le numéro de la ligne où il commence.
///
/// Analyse volontairement simple et tolérante (le code est souvent incomplet pendant
/// la frappe) : commentaires et contenu des éléments « texte brut » (script, style,
/// textarea, title) sont recopiés tels quels, une balise non terminée aussi.
public enum HTMLInstrumenter {
    /// Éléments non annotés (pas de rendu visible, ou contenu brut).
    static let skippedTags: Set<String> = ["html", "head", "meta", "link", "script", "style", "title", "base", "noscript", "template"]
    static let rawTextTags: Set<String> = ["script", "style", "textarea", "title"]

    public static func instrument(_ source: String) -> InstrumentedHTML {
        let bytes = Array(source.utf8)
        let n = bytes.count
        var out = [UInt8]()
        out.reserveCapacity(n + n / 6)
        var scripts = [UInt8]()
        var line = 1
        var i = 0

        func copy(_ range: Range<Int>) {
            for byte in bytes[range] where byte == UInt8(ascii: "\n") { line += 1 }
            out.append(contentsOf: bytes[range])
        }

        while i < n {
            let byte = bytes[i]
            guard byte == UInt8(ascii: "<"), i + 1 < n else {
                if byte == UInt8(ascii: "\n") { line += 1 }
                out.append(byte)
                i += 1
                continue
            }

            // Commentaire <!-- … -->
            if matches(bytes, at: i, "<!--") {
                let end = find(bytes, "-->", from: i + 4).map { $0 + 3 } ?? n
                copy(i..<end)
                i = end
                continue
            }

            guard isLetter(bytes[i + 1]) else {
                out.append(byte)
                i += 1
                continue
            }

            // Nom de la balise.
            var j = i + 1
            while j < n, isTagNameByte(bytes[j]) { j += 1 }
            let name = String(decoding: bytes[(i + 1)..<j], as: UTF8.self).lowercased()

            // Fin de la balise ouvrante, en respectant les guillemets.
            var k = j
            var quote: UInt8?
            while k < n {
                let c = bytes[k]
                if let q = quote {
                    if c == q { quote = nil }
                } else if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") {
                    quote = c
                } else if c == UInt8(ascii: ">") {
                    break
                }
                k += 1
            }
            guard k < n else {            // balise en cours de frappe : recopiée telle quelle
                copy(i..<n)
                break
            }

            let tagLine = line
            let tagStart = i
            let selfClosing = bytes[k - 1] == UInt8(ascii: "/")
            let alreadyTagged = find(bytes, "data-bc-line", from: j).map { $0 < k } ?? false
            if skippedTags.contains(name) || alreadyTagged {
                copy(i..<(k + 1))
            } else {
                let insertAt = selfClosing ? k - 1 : k
                copy(i..<insertAt)
                out.append(contentsOf: Array(" data-bc-line=\"\(tagLine)\"".utf8))
                copy(insertAt..<(k + 1))
            }
            let tagEnd = k + 1
            i = tagEnd

            // Contenu brut : recopié jusqu'à la balise fermante.
            if rawTextTags.contains(name), !selfClosing {
                let close = findCaseInsensitive(bytes, "</\(name)", from: i) ?? n
                copy(i..<close)
                if name == "script" {
                    scripts += bytes[tagStart..<tagEnd]   // balise ouvrante (src, type…)
                    scripts += bytes[i..<close]           // contenu
                    scripts.append(0)
                }
                i = close
            }
        }

        return InstrumentedHTML(
            html: String(decoding: out, as: UTF8.self),
            scriptSignature: String(decoding: scripts, as: UTF8.self)
        )
    }

    // MARK: - Outils

    private static func isLetter(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }

    private static func isTagNameByte(_ b: UInt8) -> Bool {
        isLetter(b) || (b >= 0x30 && b <= 0x39) || b == UInt8(ascii: "-") || b == UInt8(ascii: ":")
    }

    private static func matches(_ bytes: [UInt8], at index: Int, _ pattern: String) -> Bool {
        let p = Array(pattern.utf8)
        guard index + p.count <= bytes.count else { return false }
        return bytes[index..<(index + p.count)].elementsEqual(p)
    }

    private static func find(_ bytes: [UInt8], _ pattern: String, from start: Int) -> Int? {
        let p = Array(pattern.utf8)
        guard !p.isEmpty, bytes.count >= p.count else { return nil }
        var i = start
        while i + p.count <= bytes.count {
            if bytes[i] == p[0], bytes[i..<(i + p.count)].elementsEqual(p) { return i }
            i += 1
        }
        return nil
    }

    private static func findCaseInsensitive(_ bytes: [UInt8], _ pattern: String, from start: Int) -> Int? {
        let p = Array(pattern.lowercased().utf8)
        var i = start
        while i + p.count <= bytes.count {
            var ok = true
            for (offset, expected) in p.enumerated() {
                var b = bytes[i + offset]
                if b >= 0x41 && b <= 0x5A { b += 0x20 }
                if b != expected { ok = false; break }
            }
            if ok { return i }
            i += 1
        }
        return nil
    }
}
