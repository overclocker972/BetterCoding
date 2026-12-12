public import AIEngine
public import Foundation
public import LocalModels

/// Fournisseur d'IA qui fait tourner un modèle MLX téléchargé (dossier safetensors)
/// grâce au moteur MLX d'Apple. Rien ne quitte le Mac.
public struct MLXProvider: AIProvider {
    public let modelURL: URL
    public let displayName: String
    /// Fenêtre de contexte prévue (sert à estimer la mémoire).
    public let contextSize: Int

    public var id: String { "mlx:" + modelURL.lastPathComponent }

    public init(modelURL: URL, displayName: String? = nil, contextSize: Int = 4096) {
        self.modelURL = modelURL
        self.displayName = displayName ?? modelURL.lastPathComponent
        self.contextSize = contextSize
    }

    public init(model: InstalledModel, contextSize: Int? = nil) {
        self.init(modelURL: model.url, displayName: model.displayName,
                  contextSize: LlamaProvider.contextSize(for: model.catalogModel, requested: contextSize))
    }

    public func availability() -> AIAvailability {
        availability(runtimeInstalled: MLXRuntime.isInstalled)
    }

    func availability(runtimeInstalled: Bool) -> AIAvailability {
        guard runtimeInstalled else { return .unavailable(reasonKey: "mlx.unavailable.runtime") }
        guard ModelLibrary.isMLXFolder(modelURL) else {
            return .unavailable(reasonKey: "mlx.unavailable.missing")
        }
        let memory = ModelCompatibility.estimatedMemory(fileSize: ModelLibrary.size(of: modelURL),
                                                        contextSize: contextSize)
        if ModelCompatibility.fit(memory: memory) == .tooLarge {
            return .unavailable(reasonKey: "llama.unavailable.tooLarge")
        }
        return .available
    }

    public func stream(_ request: AIRequest) -> AsyncThrowingStream<String, any Error> {
        let (stream, continuation) = AsyncThrowingStream<String, any Error>.makeStream()
        if case .unavailable(let key) = availability() {
            continuation.finish(throwing: AIProviderError.unavailable(reasonKey: key))
            return stream
        }
        let text = TextAccumulator()
        let id = MLXWorker.shared.generate(model: modelURL, instructions: request.instructions,
                                           prompt: request.prompt,
                                           maxTokens: request.maximumResponseTokens ?? 2048,
                                           temperature: request.temperature ?? 0.2) { event in
            switch event {
            case .text(let chunk): continuation.yield(text.append(chunk))
            case .done: continuation.finish()
            case .failed(let reason): continuation.finish(throwing: MLXRuntime.Failure.worker(reason))
            }
        }
        continuation.onTermination = { termination in
            if case .cancelled = termination { MLXWorker.shared.stop(id) }
        }
        return stream
    }
}

/// Texte reçu jusqu'ici (les fournisseurs renvoient toujours le texte complet).
private final class TextAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func append(_ chunk: String) -> String {
        lock.withLock {
            text += chunk
            return text
        }
    }
}
