/// Description d'un langage « de code » (Python, Swift, JavaScript, C…) pour l'analyseur générique.
struct CodeGrammar: Sendable {
    enum HashMode: Sendable {
        /// `#` n'a pas de sens particulier (ou commence un commentaire, via `lineComments`).
        case none
        /// Directive du préprocesseur C (`#include`) en début de ligne.
        case preprocessor
        /// Directive Swift (`#if`, `#available`, `#Preview`) n'importe où.
        case directive
        /// Attribut Rust (`#[derive(...)]`, `#![...]`).
        case rustAttribute
    }

    var lineComments: [[UInt16]] = [utf16("//")]
    var blockComment: (open: [UInt16], close: [UInt16])? = (utf16("/*"), utf16("*/"))
    /// Délimiteurs de chaînes sur une seule ligne.
    var quotes: Set<UInt16> = [ascii("\""), ascii("'")]
    /// Délimiteurs de chaînes pouvant s'étendre sur plusieurs lignes, testés en premier.
    var multiline: [(quote: UInt16, count: Int)] = []
    var keywords: Set<String> = []
    var builtins: Set<String> = []
    /// Mot-clé → couleur du nom qui le suit (`def` → fonction, `class` → type).
    var declarations: [String: SyntaxKind] = [:]
    /// Préfixe d'attribut ou de décorateur (`@`).
    var attributePrefix: UInt16?
    /// Préfixe de variable (`$` en shell).
    var variablePrefix: UInt16?
    /// Préfixes de chaîne (Python : r, b, f, u).
    var stringPrefixes: Set<UInt16> = []
    /// Caractères supplémentaires permis dans un identifiant (`$` en JavaScript, `-` en shell).
    var identifierExtras: Set<UInt16> = []
    /// Un identifiant en `CasMixte` est coloré comme un type.
    var capitalizedTypes = true
    /// JSON : une chaîne suivie de `:` est une clé.
    var stringKeys = false
    /// Rust : `nom!(…)` est une macro.
    var bangMacros = false
    var hashMode: HashMode = .none

    // MARK: Langages

    static func grammar(for language: SyntaxLanguage) -> CodeGrammar? {
        switch language {
        case .python: python
        case .javascript: javascript
        case .typescript: typescript
        case .json: json
        case .swift: swift
        case .c: c
        case .cpp: cpp
        case .java: java
        case .rust: rust
        case .go: go
        case .shell: shell
        case .plain, .html, .css, .markdown: nil
        }
    }

    static let python: CodeGrammar = {
        var g = CodeGrammar()
        g.lineComments = [utf16("#")]
        g.blockComment = nil
        g.multiline = [(ascii("\""), 3), (ascii("'"), 3)]
        g.keywords = words("""
            False None True and as assert async await break class continue def del elif else except finally for \
            from global if import in is lambda match case nonlocal not or pass raise return try while with yield type
            """)
        g.builtins = words("""
            print len range int float str list dict set tuple bool bytes sum min max abs enumerate zip map filter \
            sorted reversed open input isinstance issubclass round any all super self cls object iter next repr \
            format id hex ord chr divmod pow hasattr getattr setattr callable vars dir help frozenset slice \
            Exception ValueError TypeError KeyError IndexError RuntimeError StopIteration NotImplementedError
            """)
        g.declarations = ["def": .function, "class": .type]
        g.attributePrefix = ascii("@")
        g.stringPrefixes = Set("rbfuRBFU".utf16)
        return g
    }()

    static let javascript: CodeGrammar = {
        var g = CodeGrammar()
        g.multiline = [(ascii("`"), 1)]
        g.keywords = words("""
            break case catch class const continue debugger default delete do else export extends false finally \
            for function if import in instanceof let new null return super switch this throw true try typeof \
            undefined var void while with yield async await of static get set from as
            """)
        g.builtins = words("""
            console window document Math JSON Object Array String Number Boolean Promise Map Set WeakMap Date \
            RegExp Error Symbol BigInt parseInt parseFloat isNaN setTimeout setInterval clearTimeout \
            clearInterval requestAnimationFrame fetch require module exports globalThis localStorage navigator
            """)
        g.declarations = ["function": .function, "class": .type]
        g.identifierExtras = [ascii("$")]
        g.attributePrefix = ascii("@")
        return g
    }()

    static let typescript: CodeGrammar = {
        var g = javascript
        g.keywords.formUnion(words("""
            interface type enum implements declare namespace abstract private public protected readonly keyof \
            infer is never unknown any string number boolean satisfies override
            """))
        g.declarations.merge(["interface": .type, "type": .type, "enum": .type]) { $1 }
        return g
    }()

    static let json: CodeGrammar = {
        var g = CodeGrammar()
        g.quotes = [ascii("\"")]
        g.keywords = ["true", "false", "null"]
        g.capitalizedTypes = false
        g.stringKeys = true
        return g
    }()

    static let swift: CodeGrammar = {
        var g = CodeGrammar()
        g.quotes = [ascii("\"")]
        g.multiline = [(ascii("\""), 3)]
        g.keywords = words("""
            associatedtype class deinit enum extension fileprivate func import init inout internal let open \
            operator private precedencegroup protocol public rethrows static struct subscript typealias var \
            break case catch continue default defer do else fallthrough for guard if in repeat return throw \
            throws switch where while as Any false is nil self Self super true try async await actor some any \
            nonisolated isolated mutating nonmutating override final lazy weak unowned convenience required \
            indirect get set willSet didSet consuming borrowing sending package macro
            """)
        g.builtins = words("print debugPrint min max abs zip stride fatalError precondition assert withAnimation")
        g.declarations = [
            "func": .function, "class": .type, "struct": .type, "enum": .type, "protocol": .type,
            "actor": .type, "extension": .type, "typealias": .type, "associatedtype": .type,
        ]
        g.attributePrefix = ascii("@")
        g.hashMode = .directive
        return g
    }()

    static let c: CodeGrammar = {
        var g = CodeGrammar()
        g.keywords = words("""
            auto break case char const continue default do double else enum extern float for goto if inline int \
            long register restrict return short signed sizeof static struct switch typedef union unsigned void \
            volatile while bool true false NULL id self super nil YES NO instancetype
            """)
        g.builtins = words("printf fprintf sprintf snprintf scanf malloc calloc realloc free memcpy memset strlen strcmp strcpy puts exit")
        g.declarations = ["struct": .type, "enum": .type, "union": .type]
        g.attributePrefix = ascii("@")
        g.hashMode = .preprocessor
        return g
    }()

    static let cpp: CodeGrammar = {
        var g = c
        g.keywords.formUnion(words("""
            alignas alignof and asm catch class const_cast constexpr consteval constinit decltype delete \
            dynamic_cast explicit export friend mutable namespace new noexcept nullptr operator private \
            protected public reinterpret_cast static_assert static_cast template this thread_local throw try \
            typeid typename using virtual co_await co_return co_yield concept requires override final
            """))
        g.builtins.formUnion(words("std cout cin cerr endl vector string map unordered_map set make_unique make_shared move"))
        g.declarations["class"] = .type
        g.declarations["namespace"] = .type
        return g
    }()

    static let java: CodeGrammar = {
        var g = CodeGrammar()
        g.multiline = [(ascii("\""), 3)]
        g.keywords = words("""
            abstract assert boolean break byte case catch char class const continue default do double else enum \
            extends final finally float for goto if implements import instanceof int interface long native new \
            package private protected public return short static strictfp super switch synchronized this throw \
            throws transient try void volatile while true false null var record sealed permits yield \
            fun val when object companion data is in out by init override open internal lateinit suspend typealias
            """)
        g.builtins = words("System println print printf String Math List Map ArrayList HashMap")
        g.declarations = [
            "class": .type, "interface": .type, "enum": .type, "record": .type, "object": .type, "fun": .function,
        ]
        g.attributePrefix = ascii("@")
        return g
    }()

    static let rust: CodeGrammar = {
        var g = CodeGrammar()
        g.quotes = []
        g.multiline = [(ascii("\""), 1)]
        g.keywords = words("""
            as async await break const continue crate dyn else enum extern false fn for if impl in let loop match \
            mod move mut pub ref return self Self static struct super trait true type unsafe use where while union
            """)
        g.builtins = words("Some None Ok Err Box Vec String Option Result")
        g.declarations = [
            "fn": .function, "struct": .type, "enum": .type, "trait": .type, "type": .type, "union": .type,
            "impl": .type, "mod": .type,
        ]
        g.bangMacros = true
        g.hashMode = .rustAttribute
        return g
    }()

    static let go: CodeGrammar = {
        var g = CodeGrammar()
        g.multiline = [(ascii("`"), 1)]
        g.keywords = words("""
            break case chan const continue default defer else fallthrough for func go goto if import interface \
            map package range return select struct switch type var true false nil iota
            """)
        g.builtins = words("""
            append cap close complex copy delete imag len make new panic print println real recover error string \
            int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 float32 float64 bool byte rune any fmt
            """)
        g.declarations = ["func": .function, "type": .type]
        return g
    }()

    static let shell: CodeGrammar = {
        var g = CodeGrammar()
        g.lineComments = [utf16("#")]
        g.blockComment = nil
        g.keywords = words("""
            if then else elif fi for while until do done case esac in function select return break continue exit \
            export local readonly declare unset shift source alias set trap eval exec
            """)
        g.builtins = words("""
            echo printf cd ls pwd cat grep sed awk find mkdir rm cp mv chmod chown test read sudo git swift \
            python3 pip pip3 brew npm node curl open touch xargs sort uniq head tail wc tr cut
            """)
        g.declarations = ["function": .function]
        g.variablePrefix = ascii("$")
        g.identifierExtras = [ascii("-")]
        g.capitalizedTypes = false
        return g
    }()
}

// MARK: Outils sur les caractères UTF-16

@inline(__always) func ascii(_ scalar: Unicode.Scalar) -> UInt16 { UInt16(scalar.value) }

func utf16(_ text: String) -> [UInt16] { Array(text.utf16) }

private func words(_ list: String) -> Set<String> {
    Set(list.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
}

@inline(__always) func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
@inline(__always) func isUpper(_ c: UInt16) -> Bool { c >= 65 && c <= 90 }
@inline(__always) func isLower(_ c: UInt16) -> Bool { c >= 97 && c <= 122 }
@inline(__always) func isSpace(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 13 || c == 12 }
/// Lettre ASCII, `_`, ou tout caractère non ASCII (accents, lettres d'autres alphabets).
@inline(__always) func isIdentifierStart(_ c: UInt16) -> Bool { isUpper(c) || isLower(c) || c == 95 || c >= 0x80 }
@inline(__always) func isIdentifierPart(_ c: UInt16) -> Bool { isIdentifierStart(c) || isDigit(c) }
@inline(__always) func lowercased(_ c: UInt16) -> UInt16 { isUpper(c) ? c + 32 : c }

/// Vrai si `pattern` apparaît à la position `index` de `line` (sans dépasser `end`).
@inline(__always) func matches(_ line: [UInt16], _ index: Int, _ end: Int, _ pattern: [UInt16]) -> Bool {
    guard index + pattern.count <= end else { return false }
    for offset in 0..<pattern.count where line[index + offset] != pattern[offset] { return false }
    return true
}

/// Première position de `pattern` dans `line[from..<end]`, sinon `nil`.
func find(_ pattern: [UInt16], in line: [UInt16], from: Int, end: Int, ignoringCase: Bool = false) -> Int? {
    guard !pattern.isEmpty, end - from >= pattern.count else { return nil }
    var index = from
    let last = end - pattern.count
    while index <= last {
        var ok = true
        for offset in 0..<pattern.count {
            let c = line[index + offset]
            if (ignoringCase ? lowercased(c) : c) != pattern[offset] { ok = false; break }
        }
        if ok { return index }
        index += 1
    }
    return nil
}
