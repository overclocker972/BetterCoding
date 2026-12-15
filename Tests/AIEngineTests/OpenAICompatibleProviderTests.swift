import Foundation
import Testing
@testable import AIEngine
@testable import Core

// MARK: - Faux serveur

/// Réponses d'un faux serveur, rangées par nom d'hôte (un hôte par test, donc pas de mélange).
final class FakeServer: @unchecked Sendable {
    struct Reply {
        var status = 200
        var body: String
    }

    private let lock = NSLock()
    private var handlers: [String: (URLRequest, [String: Any]) -> Reply] = [:]
    private var bodies: [String: [[String: Any]]] = [:]

    static let shared = FakeServer()

    /// Crée un hôte unique et sa session.
    static func make(_ handler: @escaping (URLRequest, [String: Any]) -> Reply) -> (host: String, session: URLSession) {
        let host = "fake-\(UUID().uuidString.lowercased()).test"
        shared.lock.withLock { shared.handlers[host] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeURLProtocol.self]
        return (host, URLSession(configuration: configuration))
    }

    static func requests(for host: String) -> [[String: Any]] {
        shared.lock.withLock { shared.bodies[host] ?? [] }
    }

    func reply(to request: URLRequest) -> Reply {
        let host = request.url?.host ?? ""
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let handler = lock.withLock { () -> ((URLRequest, [String: Any]) -> Reply)? in
            if !json.isEmpty { bodies[host, default: []].append(json) }
            return handlers[host]
        }
        return handler?(request, json) ?? Reply(status: 404, body: "{}")
    }
}

final class FakeURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let reply = FakeServer.shared.reply(to: request)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Aides

private func sse(_ chunks: [String]) -> String {
    chunks.map { chunk -> String in
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": chunk]]]])
        return "data: " + String(decoding: data, as: UTF8.self) + "\n\n"
    }.joined() + "data: [DONE]\n\n"
}

private func collect(_ stream: AsyncThrowingStream<String, any Error>) async throws -> String {
    var last = ""
    for try await text in stream { last = text }
    return last
}

private func provider(host: String, session: URLSession, model: String = "qwen", key: String? = nil) -> OpenAICompatibleProvider {
    OpenAICompatibleProvider(server: AIServer(id: "t", baseURL: "http://\(host)/v1", model: model),
                             apiKey: key, session: session)
}

// MARK: - Tests

@Suite("Serveur IA compatible OpenAI")
struct OpenAICompatibleProviderTests {
    @Test func readsStreamedAnswer() async throws {
        let (host, session) = FakeServer.make { request, body in
            #expect(request.url?.path == "/v1/chat/completions")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
            #expect(body["model"] as? String == "qwen")
            #expect(body["stream"] as? Bool == true)
            #expect(body["tools"] == nil)
            return .init(body: sse(["Bon", "jour", " !"]))
        }
        let ai = provider(host: host, session: session, key: "  secret ")
        let text = try await collect(ai.stream(AIRequest(instructions: "Sois bref.", prompt: "Salut")))
        #expect(text == "Bonjour !")
        let messages = try #require(FakeServer.requests(for: host).first?["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["system", "user"])
    }

    @Test func readsWholeJSONAnswer() async throws {
        let (host, session) = FakeServer.make { _, _ in
            .init(body: #"{"choices":[{"message":{"role":"assistant","content":"print(1)"}}]}"#)
        }
        let text = try await collect(provider(host: host, session: session).stream(AIRequest(instructions: "", prompt: "x")))
        #expect(text == "print(1)")
    }

    @Test func usesReadFileToolThenAnswers() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "bc-server-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "x = 42\n".write(to: folder.appending(path: "main.py"), atomically: true, encoding: .utf8)

        let (host, session) = FakeServer.make { _, body in
            let messages = body["messages"] as? [[String: Any]] ?? []
            if let tool = messages.last, tool["role"] as? String == "tool" {
                #expect(tool["tool_call_id"] as? String == "c1")
                #expect((tool["content"] as? String)?.contains("x = 42") == true)
                return .init(body: sse(["La variable vaut 42."]))
            }
            #expect((body["tools"] as? [[String: Any]])?.count == 2)
            let call = #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"read_file","arguments":"{\"path\":"}}]}}]}"#
            let rest = #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"main.py\"}"}}]}}]}"#
            return .init(body: "data: \(call)\n\ndata: \(rest)\n\ndata: [DONE]\n\n")
        }
        let request = AIRequest(instructions: "", prompt: "Que vaut x ?", projectRoot: folder)
        let text = try await collect(provider(host: host, session: session).stream(request))
        #expect(text == "La variable vaut 42.")
        #expect(FakeServer.requests(for: host).count == 2)
    }

    @Test func retriesWithoutToolsWhenRefused() async throws {
        let folder = FileManager.default.temporaryDirectory
        let (host, session) = FakeServer.make { _, body in
            if body["tools"] != nil {
                return .init(status: 400, body: #"{"error":{"message":"tools not supported"}}"#)
            }
            return .init(body: sse(["ok"]))
        }
        let request = AIRequest(instructions: "", prompt: "x", projectRoot: folder)
        let text = try await collect(provider(host: host, session: session).stream(request))
        #expect(text == "ok")
        #expect(FakeServer.requests(for: host).count == 2)
    }

    @Test func badKeyGivesAuthError() async throws {
        let (host, session) = FakeServer.make { _, _ in .init(status: 401, body: #"{"error":"bad key"}"#) }
        await #expect(throws: AIProviderError.unavailable(reasonKey: "aiserver.unavailable.auth")) {
            _ = try await collect(provider(host: host, session: session).stream(AIRequest(instructions: "", prompt: "x")))
        }
    }

    @Test func errorsAreTranslated() {
        typealias P = OpenAICompatibleProvider
        #expect(P.translate(URLError(.cannotConnectToHost)) as? AIProviderError
                == .unavailable(reasonKey: "aiserver.unavailable.offline"))
        #expect(P.translate(P.ServerError.http(status: 404, message: "model not found")) as? AIProviderError
                == .unavailable(reasonKey: "aiserver.unavailable.notFound"))
        #expect(P.translate(P.ServerError.http(status: 400, message: "context length exceeded")) as? AIProviderError
                == .contextTooLarge)
        #expect(P.translate(P.ServerError.http(status: 500, message: "boom")) as? AIProviderError
                == .other("HTTP 500 : boom"))
    }

    @Test func availabilityNeedsURLAndModel() {
        #expect(OpenAICompatibleProvider(server: AIServer(baseURL: "pas une url", model: "m")).availability()
                == .unavailable(reasonKey: "aiserver.unavailable.url"))
        #expect(OpenAICompatibleProvider(server: AIServer(model: " ")).availability()
                == .unavailable(reasonKey: "aiserver.unavailable.model"))
        #expect(OpenAICompatibleProvider(server: AIServer(model: "llama3")).availability() == .available)
    }

    @Test func listsModels() async throws {
        let (host, session) = FakeServer.make { request, _ in
            #expect(request.url?.path == "/v1/models")
            return .init(body: #"{"data":[{"id":"qwen2.5-coder"},{"id":"llama3"},{"id":"llama3"}]}"#)
        }
        let server = AIServer(baseURL: "http://\(host)/v1/", model: "")
        let models = try await OpenAICompatibleProvider.listModels(server: server, session: session)
        #expect(models == ["llama3", "qwen2.5-coder"])
    }

    @Test func thinkingIsHidden() {
        #expect(ThinkFilter.visible("<think>je réfléchis</think>\n\nRéponse") == "Réponse")
        #expect(ThinkFilter.visible("<think>pas fini") == "")
        #expect(ThinkFilter.visible("Texte simple") == "Texte simple")
    }

    @Test @MainActor func serverMessagesExistInBothLanguages() {
        for key in ["aiserver.unavailable.offline", "aiserver.unavailable.auth",
                    "aiserver.unavailable.notFound", "aiserver.unavailable.model", "aiserver.unavailable.url"] {
            #expect(!AIChatModel.serverMessage(key, french: true).isEmpty)
            #expect(!AIChatModel.serverMessage(key, french: false).isEmpty)
            #expect(AIChatModel.serverMessage(key, french: true) != AIChatModel.serverMessage(key, french: false))
        }
    }
}

@Suite("Réglage d'un serveur IA")
struct AIServerTests {
    @Test func normalizesAddress() {
        let server = AIServer(baseURL: "  http://localhost:11434/v1/chat/completions/ ")
        #expect(server.normalizedBase?.absoluteString == "http://localhost:11434/v1")
        #expect(server.endpoint("models")?.absoluteString == "http://localhost:11434/v1/models")
        #expect(server.isLocal)
        #expect(!AIServer(baseURL: "https://api.example.com/v1").isLocal)
        #expect(AIServer(baseURL: "ftp://x/v1").normalizedBase == nil)
    }

    @Test func providerIDRoundTrips() {
        let server = AIServer(id: "abc", model: "llama3")
        #expect(server.providerID == "server:abc")
        #expect(AIServer.serverID(in: server.providerID) == "abc")
        #expect(AIServer.serverID(in: "llama:x.gguf") == nil)
        #expect(server.displayName == "llama3")
        #expect(AIServer(name: "Mon Ollama", model: "llama3").displayName == "Mon Ollama")
    }
}
