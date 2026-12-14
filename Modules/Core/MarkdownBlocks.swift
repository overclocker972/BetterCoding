import Foundation

/// Un bloc de Markdown (titre, liste, code…) : le découpage des cellules de texte
/// d'un notebook. Le texte de chaque bloc garde sa mise en forme en ligne
/// (`**gras**`, `` `code` ``, liens), rendue ensuite par `AttributedString(markdown:)`.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    /// Élément de liste : `marker` vaut « • » ou « 1. », `depth` compte les retraits.
    case listItem(marker: String, text: String, depth: Int)
    case quote(String)
    case code(language: String, text: String)
    case rule

    /// Découpe un texte Markdown en blocs (sous-ensemble courant de CommonMark).
    public static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var fence: (marker: String, language: String, lines: [String])?

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph = []
            }
            if !quote.isEmpty {
                blocks.append(.quote(quote.joined(separator: "\n")))
                quote = []
            }
        }

        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if var open = fence {
                if trimmed.hasPrefix(open.marker) && trimmed.drop(while: { String($0) == String(open.marker.first!) }).isEmpty {
                    blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n")))
                    fence = nil
                } else {
                    open.lines.append(line)
                    fence = open
                }
                continue
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let marker = String(trimmed.prefix(3))
                let language = trimmed.drop(while: { String($0) == String(marker.first!) })
                    .trimmingCharacters(in: .whitespaces)
                fence = (marker, language, [])
                continue
            }

            if trimmed.isEmpty {
                flush()
                continue
            }

            if let heading = Self.heading(trimmed) {
                flush()
                blocks.append(heading)
                continue
            }

            if Self.isRule(trimmed) {
                flush()
                blocks.append(.rule)
                continue
            }

            if trimmed.hasPrefix(">") {
                if !paragraph.isEmpty { flush() }
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }

            if let item = Self.listItem(line) {
                flush()
                blocks.append(item)
                continue
            }

            if !quote.isEmpty { flush() }
            paragraph.append(trimmed)
        }

        if let open = fence {
            blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n")))
        }
        flush()
        return blocks
    }

    private static func heading(_ line: String) -> MarkdownBlock? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // « ## Titre ## » : les dièses de fin sont décoratifs.
        while text.hasSuffix("#") { text.removeLast() }
        return .heading(level: hashes, text: text.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func listItem(_ line: String) -> MarkdownBlock? {
        let indent = line.prefix(while: { $0 == " " || $0 == "\t" })
            .reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let body = line.drop(while: { $0 == " " || $0 == "\t" })
        let depth = indent / 2

        if let first = body.first, "-*+".contains(first), body.dropFirst().first == " " {
            var text = String(body.dropFirst(2))
            // Cases à cocher GitHub : « - [ ] » et « - [x] ».
            var marker = "•"
            if text.hasPrefix("[ ] ") { marker = "☐"; text.removeFirst(4) }
            else if text.lowercased().hasPrefix("[x] ") { marker = "☑"; text.removeFirst(4) }
            return .listItem(marker: marker, text: text, depth: depth)
        }

        let digits = body.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let after = body.dropFirst(digits.count)
        guard let punctuation = after.first, punctuation == "." || punctuation == ")",
              after.dropFirst().first == " " else { return nil }
        return .listItem(marker: "\(digits).", text: String(after.dropFirst(2)), depth: depth)
    }
}
