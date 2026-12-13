import Foundation
import Testing
@testable import LocalModels

/// Faux serveur Hugging Face : chaque test a son propre chemin.
private struct Route {
    var payload: Data
    var status = 200
    var supportsRange = true
    /// Au premier appel, coupe la connexion après ce nombre d'octets.
    var cutFirstRequestAfter: Int?
}

private enum StubServer {
    nonisolated(unsafe) private static var routes: [String: Route] = [:]
    nonisolated(unsafe) private static var ranges: [String: [String]] = [:]
    private static let lock = NSLock()

    static func register(_ path: String, _ route: Route) {
        lock.withLock { routes[path] = route; ranges[path] = [] }
    }

    /// En-têtes Range reçus (« - » s'il n'y en avait pas).
    static func receivedRanges(_ path: String) -> [String] {
        lock.withLock { ranges[path] ?? [] }
    }

    /// Note la requête et renvoie la route, ainsi que le numéro de l'appel.
    static func handle(_ path: String, range: String?) -> (Route, Int)? {
        lock.withLock {
            guard let route = routes[path] else { return nil }
            ranges[path, default: []].append(range ?? "-")
            return (route, ranges[path]!.count)
        }
    }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let range = request.value(forHTTPHeaderField: "Range")
        guard let (route, call) = StubServer.handle(url.path, range: range) else {
            client.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        var status = route.status
        var body = route.payload
        var headers = ["Content-Type": "application/octet-stream"]
        if status == 200, route.supportsRange, let range, range.hasPrefix("bytes="),
           let start = Int(range.dropFirst(6).dropLast()) {
            if start >= route.payload.count {
                status = 416
                body = Data()
            } else {
                status = 206
                body = route.payload.subdata(in: start..<route.payload.count)
                headers["Content-Range"] = "bytes \(start)-\(route.payload.count - 1)/\(route.payload.count)"
            }
        }
        headers["Content-Length"] = "\(body.count)"
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if call == 1, let cut = route.cutFirstRequestAfter {
            client.urlProtocol(self, didLoad: body.prefix(cut))
            // Laisse URLSession livrer les octets avant la coupure, comme sur un vrai réseau
            // (marge large : la suite complète charge beaucoup la machine).
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) {
                client.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            }
            return
        }
        client.urlProtocol(self, didLoad: body)
        client.urlProtocolDidFinishLoading(self)
    }
}

private func makeDownloader() throws -> ModelDownloader {
    let folder = FileManager.default.temporaryDirectory.appending(path: "bc-dl-\(UUID().uuidString)")
    return ModelDownloader(library: ModelLibrary(directory: folder)) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }
}

private func ggufPayload(_ count: Int) -> Data {
    Data("GGUF".utf8) + Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
}

/// Va jusqu'au bout du flux et renvoie les événements reçus.
private func collect(_ stream: AsyncThrowingStream<DownloadEvent, any Error>) async throws -> [DownloadEvent] {
    var events: [DownloadEvent] = []
    for try await event in stream { events.append(event) }
    return events
}

@Suite("Téléchargement des modèles")
struct ModelDownloaderTests {
    @Test func downloadsVerifiesAndInstalls() async throws {
        let downloader = try makeDownloader()
        defer { try? FileManager.default.removeItem(at: downloader.library.directory) }
        let payload = ggufPayload(2_000_000)
        StubServer.register("/full/model-Q4_K_M.gguf", Route(payload: payload))

        let url = try #require(URL(string: "https://stub.test/full/model-Q4_K_M.gguf"))
        let events = try await collect(downloader.download(from: url, fileName: "model-Q4_K_M.gguf"))

        guard case .finished(let model) = events.last else { Issue.record("pas de fin"); return }
        #expect(model.id == "model-Q4_K_M.gguf")
        #expect(model.sizeOnDisk == Int64(payload.count))
        #expect(try Data(contentsOf: model.url) == payload)
        #expect(events.contains(.progress(received: Int64(payload.count), total: Int64(payload.count))))
        #expect(downloader.partialSize(for: "model-Q4_K_M.gguf") == 0)
        #expect(downloader.library.installed().map(\.id) == ["model-Q4_K_M.gguf"])
    }

    @Test func resumesAfterAConnectionLoss() async throws {
        let downloader = try makeDownloader()
        defer { try? FileManager.default.removeItem(at: downloader.library.directory) }
        let payload = ggufPayload(1_500_000)
        StubServer.register("/resume/m.gguf", Route(payload: payload, cutFirstRequestAfter: 600_000))
        let url = try #require(URL(string: "https://stub.test/resume/m.gguf"))

        await #expect(throws: URLError.self) { try await collect(downloader.download(from: url, fileName: "m.gguf")) }
        #expect(downloader.partialSize(for: "m.gguf") == 600_000)
        #expect(downloader.library.installed().isEmpty)

        let events = try await collect(downloader.download(from: url, fileName: "m.gguf"))
        #expect(events.first == .progress(received: 600_000, total: Int64(payload.count)))
        guard case .finished(let model) = events.last else { Issue.record("pas de fin"); return }
        #expect(try Data(contentsOf: model.url) == payload)
        #expect(StubServer.receivedRanges("/resume/m.gguf") == ["-", "bytes=600000-"])
    }

    @Test func restartsWhenTheServerIgnoresResume() async throws {
        let downloader = try makeDownloader()
        defer { try? FileManager.default.removeItem(at: downloader.library.directory) }
        let payload = ggufPayload(300_000)
        StubServer.register("/norange/m.gguf", Route(payload: payload, supportsRange: false))
        try FileManager.default.createDirectory(at: downloader.library.directory, withIntermediateDirectories: true)
        try Data(repeating: 9, count: 1_000).write(to: downloader.partialURL(for: "m.gguf"))

        let url = try #require(URL(string: "https://stub.test/norange/m.gguf"))
        let events = try await collect(downloader.download(from: url, fileName: "m.gguf"))
        guard case .finished(let model) = events.last else { Issue.record("pas de fin"); return }
        #expect(try Data(contentsOf: model.url) == payload)
    }

    @Test func reportsHTTPErrors() async throws {
        let downloader = try makeDownloader()
        defer { try? FileManager.default.removeItem(at: downloader.library.directory) }
        StubServer.register("/missing/m.gguf", Route(payload: Data("Not found".utf8), status: 404))
        let url = try #require(URL(string: "https://stub.test/missing/m.gguf"))
        await #expect(throws: DownloadError.httpStatus(404)) {
            try await collect(downloader.download(from: url, fileName: "m.gguf"))
        }
    }

    @Test func rejectsFilesThatAreNotModels() async throws {
        let downloader = try makeDownloader()
        defer { try? FileManager.default.removeItem(at: downloader.library.directory) }
        StubServer.register("/html/m.gguf", Route(payload: Data("<html>connexion requise</html>".utf8)))
        let url = try #require(URL(string: "https://stub.test/html/m.gguf"))
        await #expect(throws: DownloadError.notAModel) {
            try await collect(downloader.download(from: url, fileName: "m.gguf"))
        }
        #expect(downloader.partialSize(for: "m.gguf") == 0)
        #expect(downloader.library.installed().isEmpty)
    }

    @Test func refusesAnAlreadyInstalledModel() async throws {
        let downloader = try makeDownloader()
        defer { try? FileManager.default.removeItem(at: downloader.library.directory) }
        try FileManager.default.createDirectory(at: downloader.library.directory, withIntermediateDirectories: true)
        try ggufPayload(10).write(to: downloader.library.directory.appending(path: "m.gguf"))
        let url = try #require(URL(string: "https://stub.test/never/m.gguf"))
        await #expect(throws: DownloadError.alreadyInstalled("m.gguf")) {
            try await collect(downloader.download(from: url, fileName: "m.gguf"))
        }
    }

    @Test func keepsOnlyTheLastPathComponent() {
        #expect(ModelDownloader.safeName("../../etc/x.gguf") == "x.gguf")
        #expect(ModelDownloader.safeName("..") == "model.gguf")
    }
}

@Suite("Catalogue MLX")
struct MLXCatalogTests {
    @Test func parsesTheHuggingFaceTree() throws {
        let json = """
        [{"type":"file","path":"config.json","size":900},
         {"type":"file","path":"model.safetensors","size":1000000},
         {"type":"directory","path":"extra"},
         {"type":"file","path":"README.md","size":10},
         {"type":"file","path":".gitattributes","size":5},
         {"type":"file","path":"tokenizer.json","size":7000},
         {"type":"file","path":"extra/x.json","size":1}]
        """
        let files = try MLXDownloader.parseTree(Data(json.utf8))
        #expect(files.count == 6)
        let needed = MLXCatalog.neededFiles(files).map(\.path)
        #expect(needed == ["config.json", "model.safetensors", "tokenizer.json"])
    }

    @Test func catalogModelsHaveFolders() throws {
        #expect(!MLXCatalog.models.isEmpty)
        for model in MLXCatalog.models {
            #expect(MLXCatalog.model(forFolder: model.folderName)?.id == model.id)
            #expect(!model.folderName.contains("/"))
            #expect(model.treeURL.absoluteString.contains(model.repository))
        }
    }
}
