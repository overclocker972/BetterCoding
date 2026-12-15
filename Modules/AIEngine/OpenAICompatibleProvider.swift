public import Foundation
public import Core

/// Fournisseur d'IA qui parle à un serveur compatible avec l'API d'OpenAI :
/// Ollama, LM Studio, llama-server, vLLM… ou une API en ligne avec une clé.
///
/// Il fait tout ce que fait Apple Intelligence : réponses en direct (streaming),
/// et lecture des fichiers du projet grâce aux outils `read_file` et `list_files`
/// (si le serveur et le modèle gèrent les appels d'outils ; sinon, on s'en passe).
public struct OpenAICompatibleProvider: AIProvider {
    public let server: AIServer
    let apiKey: String?
    let session: URLSession
    /// Nombre maximal d'allers-retours avec les outils pour une réponse.
    static let maxToolRounds = 6

    public init(server: AIServer, apiKey: String? = nil, session: URLSession = .shared) {
        self.server = server
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = (key?.isEmpty ?? true) ? nil : key
        self.session = session
    }

    public var id: String { server.providerID }
    public var displayName: String { server.displayName }
    public var contextSize: Int { server.contextSize > 0 ? server.contextSize : 8192 }

    public func availability() -> AIAvailability {
        guard server.normalizedBase != nil else { return .unavailable(reasonKey: "aiserver.unavailable.url") }
        guard !server.model.trimmingCharacters(in: .whitespaces).isEmpty else {
            return .unavailable(reasonKey: "aiserver.unavailable.model")
        }
        return .available
    }

    public func stream(_ request: AIRequest) -> AsyncThrowingStream<String, any Error> {
        let (stream, continuation) = AsyncThrowingStream<String, any Error>.makeStream()
        if case .unavailable(let key) = availability() {
            continuation.finish(throwing: AIProviderError.unavailable(reasonKey: key))
            return stream
        }
        let task = Task {
            do {
                try await run(request) { continuation.yield($0) }
                continuation.finish()
            } catch is CancellationError {
                continuation.finish()
            } catch let error as URLError where error.code == .cancelled {
                continuation.finish()
            } catch {
                continuation.finish(throwing: Self.translate(error))
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    // MARK: - Conversation avec outils

    private func run(_ request: AIRequest, yield: @Sendable (String) -> Void) async throws {
        var messages: [[String: Any]] = []
        if !request.instructions.isEmpty {
            messages.append(["role": "system", "content": request.instructions])
        }
        messages.append(["role": "user", "content": request.prompt])

        let sandbox = request.projectRoot.map { ProjectSandbox(root: $0) }
        var useTools = sandbox != nil
        var round = 0
        while true {
            let offerTools = useTools && round < Self.maxToolRounds
            let result: RoundResult
            do {
                result = try await performRound(messages: messages, request: request,
                                                tools: offerTools, yield: yield)
            } catch ServerError.http(let status, _) where offerTools && round == 0 && status == 400 {
                // Le serveur (ou le modèle) ne gère pas les outils : on recommence sans.
                useTools = false
                continue
            }
            guard offerTools, let sandbox, !result.toolCalls.isEmpty else { return }

            var assistant: [String: Any] = [
                "role": "assistant",
                "tool_calls": result.toolCalls.map { call in
                    ["id": call.id, "type": "function",
                     "function": ["name": call.name, "arguments": call.arguments]] as [String: Any]
                },
            ]
            assistant["content"] = result.rawText.isEmpty ? NSNull() : result.rawText
            messages.append(assistant)
            for call in result.toolCalls {
                messages.append(["role": "tool", "tool_call_id": call.id,
                                 "content": Self.execute(call, in: sandbox)])
            }
            round += 1
        }
    }

    struct ToolCall: Equatable {
        var id: String
        var name: String
        var arguments: String
    }

    struct RoundResult {
        var rawText = ""
        var toolCalls: [ToolCall] = []
    }

    enum ServerError: Error, Equatable {
        case http(status: Int, message: String)
    }

    private func performRound(messages: [[String: Any]], request: AIRequest, tools: Bool,
                              yield: @Sendable (String) -> Void) async throws -> RoundResult {
        guard let url = server.endpoint("chat/completions") else {
            throw AIProviderError.unavailable(reasonKey: "aiserver.unavailable.url")
        }
        var body: [String: Any] = [
            "model": server.model.trimmingCharacters(in: .whitespaces),
            "messages": messages,
            "stream": true,
        ]
        if let temperature = request.temperature { body["temperature"] = temperature }
        if let maxTokens = request.maximumResponseTokens { body["max_tokens"] = maxTokens }
        if tools { body["tools"] = Self.toolDefinitions }

        var urlRequest = URLRequest(url: url, timeoutInterval: 300)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        if let apiKey { urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await session.bytes(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if !(200..<300).contains(status) {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > 64_000 { break }
            }
            throw ServerError.http(status: status, message: Self.errorMessage(in: data))
        }

        var parser = StreamParser()
        var lastTokens = 0
        var lastVisible = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard parser.consume(line) else { continue }
            let visible = ThinkFilter.visible(parser.text)
            if visible != lastVisible {
                lastVisible = visible
                yield(visible)
            }
            let tokens = TokenEstimator.estimate(parser.text)
            if tokens > lastTokens {
                TokenRateMeter.shared.record(tokens: tokens - lastTokens)
                lastTokens = tokens
            }
        }
        try parser.finish()
        let visible = ThinkFilter.visible(parser.text)
        if visible != lastVisible { yield(visible) }
        return RoundResult(rawText: parser.text, toolCalls: parser.toolCalls)
    }

    // MARK: - Outils

    static var toolDefinitions: [[String: Any]] { [
        [
            "type": "function",
            "function": [
                "name": "read_file",
                "description": "Read a text file of the open project. Paths are relative to the project folder.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string",
                                 "description": "Path relative to the project folder, e.g. src/main.py"],
                    ],
                    "required": ["path"],
                ] as [String: Any],
            ] as [String: Any],
        ],
        [
            "type": "function",
            "function": [
                "name": "list_files",
                "description": "List the files and folders of a folder of the open project (folders end with /).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "folder": ["type": "string",
                                   "description": "Folder relative to the project, empty for the project root"],
                    ],
                ] as [String: Any],
            ] as [String: Any],
        ],
    ] }

    static func execute(_ call: ToolCall, in sandbox: ProjectSandbox) -> String {
        let arguments = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
        do {
            switch call.name {
            case "read_file", "readFile":
                return try sandbox.readText(arguments["path"] as? String ?? "")
            case "list_files", "listFiles":
                let items = try sandbox.list(arguments["folder"] as? String ?? "")
                return items.isEmpty ? "(empty)" : items.joined(separator: "\n")
            default:
                return "Unknown tool: \(call.name)"
            }
        } catch let failure as ProjectSandbox.Failure {
            switch failure {
            case .outsideProject(let path): return "Refused: \(path) is outside the project."
            case .notFound(let path): return "Not found: \(path)"
            case .notText(let path): return "Not a text file: \(path)"
            }
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }

    // MARK: - Erreurs

    static func errorMessage(in data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = json["error"] as? String { return message }
            if let message = json["message"] as? String { return message }
            if let message = json["detail"] as? String { return message }
        }
        return String(decoding: data.prefix(500), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Traduit les erreurs réseau et HTTP en erreurs communes.
    static func translate(_ error: any Error) -> any Error {
        if let error = error as? AIProviderError { return error }
        if let error = error as? URLError {
            switch error.code {
            case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .networkConnectionLost,
                 .dnsLookupFailed, .timedOut, .secureConnectionFailed:
                return AIProviderError.unavailable(reasonKey: "aiserver.unavailable.offline")
            default:
                return AIProviderError.other(error.localizedDescription)
            }
        }
        if case ServerError.http(let status, let message) = error {
            let lower = message.lowercased()
            if status == 401 || status == 403 {
                return AIProviderError.unavailable(reasonKey: "aiserver.unavailable.auth")
            }
            if lower.contains("context") && (lower.contains("length") || lower.contains("window")
                || lower.contains("exceed") || lower.contains("too long") || lower.contains("too large")) {
                return AIProviderError.contextTooLarge
            }
            if status == 404 {
                return AIProviderError.unavailable(reasonKey: "aiserver.unavailable.notFound")
            }
            return AIProviderError.other(message.isEmpty ? "HTTP \(status)" : "HTTP \(status) : \(message)")
        }
        if case StreamParser.Failure.server(let message) = error {
            let lower = message.lowercased()
            if lower.contains("context") { return AIProviderError.contextTooLarge }
            return AIProviderError.other(message)
        }
        return AIProviderError.other(error.localizedDescription)
    }

    // MARK: - Liste des modèles

    /// Modèles proposés par le serveur (`GET /models`), triés par nom.
    public static func listModels(server: AIServer, apiKey: String? = nil,
                                  session: URLSession = .shared) async throws -> [String] {
        guard let url = server.endpoint("models") else {
            throw AIProviderError.unavailable(reasonKey: "aiserver.unavailable.url")
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard (200..<300).contains(status) else {
                throw ServerError.http(status: status, message: errorMessage(in: data))
            }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let entries = (json?["data"] as? [[String: Any]]) ?? (json?["models"] as? [[String: Any]]) ?? []
            let names = entries.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
            return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        } catch {
            throw translate(error)
        }
    }
}

// MARK: - Lecture du flux

/// Lit les lignes d'une réponse en flux (Server-Sent Events) ou d'une réponse JSON entière.
struct StreamParser {
    enum Failure: Error, Equatable {
        case server(String)
        case unreadable
    }

    private(set) var text = ""
    private var calls: [Int: OpenAICompatibleProvider.ToolCall] = [:]
    private var sawEvent = false
    private var raw = ""

    var toolCalls: [OpenAICompatibleProvider.ToolCall] {
        calls.keys.sorted().compactMap { calls[$0] }.filter { !$0.name.isEmpty }
    }

    /// Traite une ligne. Renvoie vrai si le texte a pu changer.
    mutating func consume(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("data:") else {
            if !sawEvent && !line.hasPrefix(":") && !line.hasPrefix("event:") { raw += line + "\n" }
            return false
        }
        sawEvent = true
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if let message = Self.serverError(in: json) {
            raw = ""
            errorMessage = message
            return false
        }
        guard let choice = (json["choices"] as? [[String: Any]])?.first else { return false }
        let delta = (choice["delta"] as? [String: Any]) ?? (choice["message"] as? [String: Any]) ?? [:]
        return apply(delta)
    }

    private var errorMessage: String?

    /// Fin du flux : lit une réponse JSON entière si le serveur n'a pas fait de flux.
    mutating func finish() throws {
        if let errorMessage { throw Failure.server(errorMessage) }
        guard !sawEvent else { return }
        let body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else {
            throw Failure.unreadable
        }
        if let message = Self.serverError(in: json) { throw Failure.server(message) }
        if let choice = (json["choices"] as? [[String: Any]])?.first,
           let message = choice["message"] as? [String: Any] {
            _ = apply(message)
        }
    }

    private mutating func apply(_ delta: [String: Any]) -> Bool {
        var changed = false
        if let content = delta["content"] as? String, !content.isEmpty {
            text += content
            changed = true
        }
        for (position, entry) in ((delta["tool_calls"] as? [[String: Any]]) ?? []).enumerated() {
            let index = (entry["index"] as? Int) ?? position
            var call = calls[index] ?? .init(id: "", name: "", arguments: "")
            if let id = entry["id"] as? String, !id.isEmpty { call.id = id }
            if let function = entry["function"] as? [String: Any] {
                if let name = function["name"] as? String, !name.isEmpty, call.name != name {
                    call.name += name
                }
                if let arguments = function["arguments"] as? String {
                    call.arguments += arguments
                } else if let arguments = function["arguments"] as? [String: Any],
                          let data = try? JSONSerialization.data(withJSONObject: arguments) {
                    call.arguments = String(decoding: data, as: UTF8.self)
                }
            }
            if call.id.isEmpty { call.id = "call_\(index)" }
            calls[index] = call
        }
        return changed
    }

    private static func serverError(in json: [String: Any]) -> String? {
        if let error = json["error"] as? [String: Any] { return error["message"] as? String ?? "error" }
        if let error = json["error"] as? String { return error }
        return nil
    }
}

// MARK: - Raisonnement caché

/// Retire le raisonnement des modèles « qui réfléchissent » (`<think>…</think>`) :
/// seul le texte de la réponse est montré et écrit dans l'éditeur.
public enum ThinkFilter {
    public static func visible(_ text: String) -> String {
        guard text.contains("<think>") else { return text }
        var result = ""
        var rest = Substring(text)
        while let open = rest.range(of: "<think>") {
            result += rest[..<open.lowerBound]
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "</think>") else { return trimmed(result) }
            rest = after[close.upperBound...]
        }
        result += rest
        return trimmed(result)
    }

    private static func trimmed(_ text: String) -> String {
        String(text.drop(while: { $0.isNewline || $0 == " " }))
    }
}
