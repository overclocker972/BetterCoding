import AIEngine
import Core
public import Foundation
import Synchronization
import llama

/// Réglages de chargement d'un modèle GGUF.
public struct LlamaConfiguration: Sendable, Hashable {
    /// Fichier .gguf.
    public var modelURL: URL
    /// Fenêtre de contexte voulue (bornée par celle de l'entraînement du modèle).
    public var contextSize: Int
    /// Couches envoyées au GPU (Metal). 0 = tout sur le processeur.
    public var gpuLayers: Int

    public init(modelURL: URL, contextSize: Int = 4096, gpuLayers: Int = 999) {
        self.modelURL = modelURL
        self.contextSize = contextSize
        self.gpuLayers = gpuLayers
    }
}

/// Drapeau d'arrêt partagé entre le flux (annulé par l'interface) et la génération.
final class StopFlag: Sendable {
    private let value = Atomic<Bool>(false)
    func stop() { value.store(true, ordering: .relaxed) }
    var isStopped: Bool { value.load(ordering: .relaxed) }
}

/// Un modèle llama.cpp chargé en mémoire, avec son contexte.
///
/// N'est utilisé que depuis la file série de `LlamaRuntime` : jamais deux générations
/// en même temps (un seul modèle tient dans la mémoire d'un petit Mac).
final class LlamaEngine: @unchecked Sendable {
    let configuration: LlamaConfiguration
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    /// Taille réelle du contexte, en jetons.
    let contextSize: Int

    init(configuration: LlamaConfiguration) throws {
        LlamaRuntime.initializeBackend()
        self.configuration = configuration
        let path = configuration.modelURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            throw AIProviderError.unavailable(reasonKey: "llama.unavailable.missing")
        }

        var modelParams = llama_model_default_params()
        modelParams.n_gpu_layers = Int32(clamping: configuration.gpuLayers)
        var loaded = llama_model_load_from_file(path, modelParams)
        if loaded == nil && configuration.gpuLayers > 0 {
            // Sans GPU utilisable, on retente sur le processeur seul.
            modelParams.n_gpu_layers = 0
            loaded = llama_model_load_from_file(path, modelParams)
        }
        guard let model = loaded else {
            throw AIProviderError.unavailable(reasonKey: "llama.unavailable.loadFailed")
        }

        let trained = Int(llama_model_n_ctx_train(model))
        let wanted = max(512, configuration.contextSize)
        let size = trained > 0 ? min(wanted, trained) : wanted
        var contextParams = llama_context_default_params()
        contextParams.n_ctx = UInt32(size)
        contextParams.n_batch = 512
        let threads = Int32(LlamaRuntime.threadCount)
        contextParams.n_threads = threads
        contextParams.n_threads_batch = threads
        guard let context = llama_init_from_model(model, contextParams) else {
            llama_model_free(model)
            throw AIProviderError.unavailable(reasonKey: "llama.unavailable.loadFailed")
        }
        self.model = model
        self.context = context
        self.vocab = llama_model_get_vocab(model)
        self.contextSize = Int(llama_n_ctx(context))
    }

    deinit {
        llama_free(context)
        llama_model_free(model)
    }

    // MARK: - Génération

    /// Génère la réponse ; `onText` reçoit le texte complet à chaque nouveau jeton.
    func generate(_ request: AIRequest, stop: StopFlag, onText: (String) -> Void) throws {
        llama_memory_clear(llama_get_memory(context), true)

        let prompt = formatPrompt(system: request.instructions, user: request.prompt)
        let tokens = tokenize(prompt)
        // On garde au moins quelques jetons pour la réponse.
        guard !tokens.isEmpty, tokens.count + 16 < contextSize else {
            throw AIProviderError.contextTooLarge
        }
        var budget = contextSize - tokens.count
        if let maximum = request.maximumResponseTokens, maximum > 0 {
            budget = min(budget, maximum)
        }

        guard let batch = llama_batch_ext_init(context) else {
            throw AIProviderError.other("llama.cpp: batch")
        }
        defer { llama_batch_ext_free(batch) }

        // 1. Lecture de la demande, par paquets.
        var position: Int32 = 0
        for (offset, token) in tokens.enumerated() {
            if stop.isStopped { return }
            var index = llama_batch_ext_add_token(batch, 0, token)
            if index == -1 {
                // Paquet plein : on le traite, puis on recommence avec un paquet vide.
                try process(batch)
                llama_batch_ext_clear(batch)
                index = llama_batch_ext_add_token(batch, 0, token)
            }
            guard index >= 0 else { throw AIProviderError.other("llama.cpp: batch \(index)") }
            var pos = position
            _ = llama_batch_ext_set_pos(batch, index, &pos)
            if offset == tokens.count - 1 {
                _ = llama_batch_ext_set_output_logits(batch, index, true)
            }
            position += 1
        }
        try process(batch)

        // 2. Production de la réponse, jeton par jeton.
        let sampler = makeSampler(temperature: request.temperature)
        defer { llama_sampler_free(sampler) }
        var text = UTF8Accumulator()
        var piece = [CChar](repeating: 0, count: 256)
        for _ in 0..<budget {
            if stop.isStopped { break }
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }

            var count = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if count < 0 {
                piece = [CChar](repeating: 0, count: Int(-count))
                count = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            }
            if count > 0 {
                let before = text.text
                let now = text.append(piece[0..<Int(count)].map { UInt8(bitPattern: $0) })
                if now != before { onText(now) }
            }
            TokenRateMeter.shared.record(tokens: 1)

            llama_batch_ext_clear(batch)
            let index = llama_batch_ext_add_token(batch, 0, token)
            guard index >= 0 else { throw AIProviderError.other("llama.cpp: batch \(index)") }
            var pos = position
            _ = llama_batch_ext_set_pos(batch, index, &pos)
            _ = llama_batch_ext_set_output_logits(batch, index, true)
            position += 1
            try process(batch)
        }
        let before = text.text
        let final = text.finish()
        if final != before { onText(final) }
    }

    private func process(_ batch: OpaquePointer) throws {
        let result = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
        switch result {
        case 0: return
        case 1: throw AIProviderError.contextTooLarge
        case 2: throw CancellationError()
        default: throw AIProviderError.other("llama.cpp: decode \(result)")
        }
    }

    // MARK: - Demande

    /// Applique le modèle de chat du fichier GGUF (sinon ChatML).
    func formatPrompt(system: String, user: String) -> String {
        guard let template = llama_model_chat_template(model, nil) else {
            return ChatMLFormatter.format(system: system, user: user)
        }
        var roles: [(String, String)] = []
        if !system.isEmpty { roles.append(("system", system)) }
        roles.append(("user", user))

        // Chaînes C stables le temps de l'appel.
        let strings = roles.flatMap { [strdup($0.0), strdup($0.1)] }
        defer { strings.forEach { free($0) } }
        var messages: [llama_chat_message] = stride(from: 0, to: strings.count, by: 2).map {
            llama_chat_message(role: UnsafePointer(strings[$0]), content: UnsafePointer(strings[$0 + 1]))
        }

        let characters = system.utf8.count + user.utf8.count
        var buffer = [CChar](repeating: 0, count: max(1024, characters * 2 + 512))
        var length = llama_chat_apply_template(template, &messages, messages.count, true, &buffer, Int32(buffer.count))
        if length > Int32(buffer.count) {
            buffer = [CChar](repeating: 0, count: Int(length) + 1)
            length = llama_chat_apply_template(template, &messages, messages.count, true, &buffer, Int32(buffer.count))
        }
        guard length > 0 else { return ChatMLFormatter.format(system: system, user: user) }
        return String(decoding: buffer[0..<Int(length)].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    func tokenize(_ text: String) -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
        var count = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        if count < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-count))
            count = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, true)
        }
        return count > 0 ? Array(tokens[0..<Int(count)]) : []
    }

    /// Chaîne de tirage : répétitions pénalisées, top-k, top-p, min-p, température.
    /// Température 0 → toujours le jeton le plus probable (réponses reproductibles).
    private func makeSampler(temperature: Double?) -> UnsafeMutablePointer<llama_sampler> {
        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())!
        let temperature = Float(temperature ?? 0.7)
        llama_sampler_chain_add(chain, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(chain, llama_sampler_init_penalties(llama_vocab_n_tokens(vocab), 64, 1.1, 0, 0))
        if temperature <= 0 {
            llama_sampler_chain_add(chain, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.95, 1))
            llama_sampler_chain_add(chain, llama_sampler_init_min_p(0.05, 1))
            llama_sampler_chain_add(chain, llama_sampler_init_temp(temperature))
            llama_sampler_chain_add(chain, llama_sampler_init_dist(LLAMA_DEFAULT_SEED))
        }
        return chain
    }
}

/// Point d'entrée unique vers llama.cpp : initialisation, modèle chargé, file d'exécution.
public enum LlamaRuntime {
    /// Toutes les opérations llama.cpp passent par cette file (une à la fois).
    static let queue = DispatchQueue(label: "BetterCoding.llama", qos: .userInitiated)
    nonisolated(unsafe) static var loaded: LlamaEngine?

    private static let backend: Void = {
        // On ne garde que les erreurs : llama.cpp est très bavard.
        llama_log_set({ level, text, _ in
            guard level == GGML_LOG_LEVEL_ERROR, let text else { return }
            fputs(text, stderr)
        }, nil)
        llama_backend_init()
    }()

    static func initializeBackend() { _ = backend }

    /// Cœurs performance (les cœurs économes ralentissent le calcul).
    static var threadCount: Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0) == 0, value > 0 {
            return Int(value)
        }
        return max(1, ProcessInfo.processInfo.activeProcessorCount / 2)
    }

    /// Modèle prêt pour cette configuration (charge et remplace l'ancien si besoin).
    /// À appeler sur `queue`.
    static func engine(for configuration: LlamaConfiguration) throws -> LlamaEngine {
        dispatchPrecondition(condition: .onQueue(queue))
        if let loaded, loaded.configuration == configuration { return loaded }
        loaded = nil // libère l'ancien modèle avant de charger le nouveau
        let engine = try LlamaEngine(configuration: configuration)
        loaded = engine
        registerExitCleanup()
        return engine
    }

    private nonisolated(unsafe) static var exitCleanupRegistered = false

    /// llama.cpp vérifie à la fermeture que le GPU n'a plus rien en mémoire : on
    /// libère donc le modèle avant. Enregistré après le premier chargement pour
    /// passer avant les destructeurs du GPU (les fonctions de sortie s'exécutent
    /// dans l'ordre inverse de leur enregistrement).
    private static func registerExitCleanup() {
        guard !exitCleanupRegistered else { return }
        exitCleanupRegistered = true
        atexit {
            LlamaRuntime.current.withLock { $0?.stop() }
            LlamaRuntime.queue.sync { LlamaRuntime.loaded = nil }
        }
    }

    /// Génération en cours (pour l'arrêter à la fermeture de l'app).
    static let current = Mutex<StopFlag?>(nil)

    /// Libère la mémoire du modèle chargé (changement de modèle, mémoire faible).
    public static func unload() {
        queue.async { loaded = nil }
    }

    /// Libère le modèle chargé s'il ne correspond à aucune de ces configurations
    /// (modèle abandonné ou taille de contexte changée).
    public static func unload(keeping configurations: Set<LlamaConfiguration>) {
        queue.async {
            if let engine = loaded, !configurations.contains(engine.configuration) { loaded = nil }
        }
    }
}
