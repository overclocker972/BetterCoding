public import AIEngine
import Foundation
public import LocalModels

/// Fournisseur d'IA qui fait tourner un modèle GGUF téléchargé, directement dans
/// l'app grâce à llama.cpp (processeur + GPU Metal). Rien ne quitte le Mac.
public struct LlamaProvider: AIProvider {
    public let configuration: LlamaConfiguration
    public let displayName: String

    public var id: String { "llama:" + configuration.modelURL.lastPathComponent }
    public var contextSize: Int { configuration.contextSize }

    public init(configuration: LlamaConfiguration, displayName: String? = nil) {
        self.configuration = configuration
        self.displayName = displayName ?? configuration.modelURL.deletingPathExtension().lastPathComponent
    }

    /// Fournisseur pour un modèle de la bibliothèque.
    /// `contextSize` : fenêtre voulue (bornée par celle du modèle) ; `nil` = automatique.
    public init(model: InstalledModel, contextSize: Int? = nil) {
        let size = Self.contextSize(for: model.catalogModel, requested: contextSize)
        self.init(configuration: LlamaConfiguration(modelURL: model.url, contextSize: size),
                  displayName: model.displayName)
    }

    /// Fenêtre de contexte utilisée : 8192 au plus en automatique, jamais plus que le modèle.
    public static func contextSize(for catalog: CatalogModel?, requested: Int? = nil) -> Int {
        let limit = catalog?.contextSize ?? 32_768
        if let requested, requested > 0 { return max(512, min(requested, limit)) }
        return catalog.map { min($0.contextSize, 8192) } ?? 4096
    }

    public func availability() -> AIAvailability {
        let url = configuration.modelURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .unavailable(reasonKey: "llama.unavailable.missing")
        }
        guard ModelLibrary.isGGUF(url) else {
            return .unavailable(reasonKey: "llama.unavailable.notGGUF")
        }
        let memory = ModelCompatibility.estimatedMemory(fileSize: ModelLibrary.size(of: url),
                                                        contextSize: configuration.contextSize)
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
        let stop = StopFlag()
        continuation.onTermination = { _ in stop.stop() }
        let configuration = configuration
        LlamaRuntime.queue.async {
            guard !stop.isStopped else { return continuation.finish() }
            do {
                let engine = try LlamaRuntime.engine(for: configuration)
                LlamaRuntime.current.withLock { $0 = stop }
                defer { LlamaRuntime.current.withLock { $0 = nil } }
                try engine.generate(request, stop: stop) { continuation.yield($0) }
                continuation.finish()
            } catch is CancellationError {
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        return stream
    }

    /// Charge le modèle à l'avance (pour que la première réponse arrive vite).
    public func preload() async throws {
        let configuration = configuration
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            LlamaRuntime.queue.async {
                continuation.resume(with: Result { _ = try LlamaRuntime.engine(for: configuration) })
            }
        }
    }
}
