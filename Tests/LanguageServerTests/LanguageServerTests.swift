import Foundation
@testable import LanguageServer
import Testing

@Suite struct FramingTests {
    @Test func encodeAddsContentLength() {
        let data = LSPFraming.encode(["a": 1])
        let text = String(decoding: data, as: UTF8.self)
        #expect(text == "Content-Length: 7\r\n\r\n{\"a\":1}")
    }

    @Test func decoderSplitsAcrossChunks() {
        var decoder = LSPFrameDecoder()
        let one = LSPFraming.encode(["id": 1, "result": "é"])
        let two = LSPFraming.encode(["method": "x"])
        var all = one
        all.append(two)
        let cut = one.count - 3
        let first = decoder.append(all.prefix(cut))
        #expect(first.isEmpty)
        let rest = decoder.append(all.dropFirst(cut))
        #expect(rest.count == 2)
        #expect(rest.first?["result"]?.stringValue == "é")
        #expect(rest.last?["method"]?.stringValue == "x")
    }

    @Test func decoderSkipsBadHeader() {
        var decoder = LSPFrameDecoder()
        var data = Data("X-Junk: 1\r\n\r\n".utf8)
        data.append(LSPFraming.encode(["ok": true]))
        let messages = decoder.append(data)
        #expect(messages.count == 1)
        #expect(messages.first?["ok"] == .bool(true))
    }

    @Test func contentLengthIsCaseInsensitive() {
        #expect(LSPFrameDecoder.contentLength(in: "content-length: 12\r\nContent-Type: x") == 12)
    }
}

@Suite struct JSONTests {
    @Test func roundTrip() {
        let value: JSON = ["s": "texte", "n": 3, "f": .number(1.5), "b": false, "z": nil, "a": [1, "deux"]]
        let decoded = JSON(data: value.encoded())
        #expect(decoded == value)
    }

    @Test func boolIsNotNumber() {
        #expect(JSON(data: Data("[true, 1]".utf8)) == .array([.bool(true), .number(1)]))
    }
}

@Suite struct TypesTests {
    @Test func diagnosticsPublication() throws {
        let params: JSON = [
            "uri": "file:///tmp/a.py",
            "diagnostics": [
                ["range": ["start": ["line": 2, "character": 4], "end": ["line": 2, "character": 9]],
                 "severity": 2, "message": "inutilisé", "source": "jedi"],
                ["message": "sans plage"],
            ],
        ]
        let publication = try #require(LSPDiagnostic.publication(from: params))
        #expect(publication.url.path == "/tmp/a.py")
        #expect(publication.diagnostics.count == 1)
        #expect(publication.diagnostics.first?.severity == .warning)
        #expect(publication.diagnostics.first?.range.start == LSPPosition(line: 2, character: 4))
    }

    @Test func definitionResultForms() {
        let range: JSON = ["start": ["line": 1, "character": 0], "end": ["line": 1, "character": 3]]
        #expect(LSPLocation.list(from: nil).isEmpty)
        #expect(LSPLocation.list(from: .null).isEmpty)
        #expect(LSPLocation.list(from: ["uri": "file:///a.swift", "range": range]).count == 1)
        let links = LSPLocation.list(from: [["targetUri": "file:///b.swift", "targetRange": range, "targetSelectionRange": range]])
        #expect(links.first?.url.lastPathComponent == "b.swift")
    }

    @Test func configurationReplyHasOneNullPerItem() {
        let reply = LanguageServerClient.reply(to: "workspace/configuration", params: ["items": [[:], [:]]])
        #expect(reply == .array([.null, .null]))
    }

    @Test func languageIDs() {
        #expect(LanguageServerCatalog.languageID(forExtension: "PY") == "python")
        #expect(LanguageServerCatalog.languageID(forExtension: "swift") == "swift")
        #expect(LanguageServerCatalog.languageID(forExtension: "txt") == nil)
    }
}

/// Vrai serveur : jedi-language-server du Python embarqué (test ignoré s'il manque).
@Suite struct LiveServerTests {
    static var python: URL? {
        guard let path = ProcessInfo.processInfo.environment["BC_PYTHON"] else { return nil }
        let url = URL(fileURLWithPath: path)
        return LanguageServerCatalog.hasModule("jedi_language_server", python: url) ? url : nil
    }

    @Test(.enabled(if: python != nil), .timeLimit(.minutes(1)))
    func jediDiagnosticsAndDefinition() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lsp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "main.py")
        let source = "def carre(x):\n    return x * x\n\nprint(carre(3))\ndef (\n"
        try source.write(to: file, atomically: true, encoding: .utf8)

        let catalog = LanguageServerCatalog(python: Self.python)
        let command = try #require(catalog.command(forLanguage: "python"))
        let received = Mutex<[LSPDiagnostic]?>(nil)
        let client = LanguageServerClient(command: command, root: folder) { _, diagnostics in
            received.withLock { $0 = diagnostics }
        }
        let started = await client.start()
        #expect(started)
        client.open(file, languageID: "python", text: source)

        var diagnostics: [LSPDiagnostic]?
        for _ in 0..<100 {
            diagnostics = received.withLock { $0 }
            if diagnostics?.isEmpty == false { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(diagnostics?.isEmpty == false)

        let locations = await client.definition(of: file, at: LSPPosition(line: 3, character: 7))
        #expect(locations.first?.range.start.line == 0)
        client.stop()
    }
}

import Synchronization
