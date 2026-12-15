import AIEngine
import Core
import Foundation
import LocalModels
import Testing
@testable import LocalInference

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "bc-llama-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Texte llama.cpp")
struct LlamaTextTests {
    @Test func asciiPassesThrough() {
        var acc = UTF8Accumulator()
        #expect(acc.append(Array("Bonjour".utf8)) == "Bonjour")
        #expect(acc.finish() == "Bonjour")
    }

    @Test func holdsSplitMultibyteCharacters() {
        // « é » = C3 A9, « 🎵 » = F0 9F 8E B5 : découpés entre deux morceaux.
        var acc = UTF8Accumulator()
        #expect(acc.append([0x63, 0x61, 0x66, 0xC3]) == "caf")
        #expect(acc.append([0xA9, 0x20, 0xF0, 0x9F]) == "café ")
        #expect(acc.append([0x8E]) == "café ")
        #expect(acc.append([0xB5]) == "café 🎵")
        #expect(acc.finish() == "café 🎵")
    }

    @Test func finishFlushesBrokenTail() {
        var acc = UTF8Accumulator()
        acc.append([0x61, 0xE2, 0x82])
        #expect(acc.text == "a")
        #expect(acc.finish().hasPrefix("a"))
        #expect(acc.finish().count == 2)
    }

    @Test func incompleteTailLength() {
        #expect(UTF8Accumulator.incompleteTailLength([0x61]) == 0)
        #expect(UTF8Accumulator.incompleteTailLength([0x61, 0xC3]) == 1)
        #expect(UTF8Accumulator.incompleteTailLength([0xC3, 0xA9]) == 0)
        #expect(UTF8Accumulator.incompleteTailLength([0xF0, 0x9F, 0x8E]) == 3)
        #expect(UTF8Accumulator.incompleteTailLength([0xF0, 0x9F, 0x8E, 0xB5]) == 0)
    }

    @Test func chatMLWithSystem() {
        let text = ChatMLFormatter.format(system: "Sois bref.", user: "Salut")
        #expect(text == "<|im_start|>system\nSois bref.<|im_end|>\n<|im_start|>user\nSalut<|im_end|>\n<|im_start|>assistant\n")
    }

    @Test func chatMLWithoutSystem() {
        let text = ChatMLFormatter.format(system: "", user: "Salut")
        #expect(text == "<|im_start|>user\nSalut<|im_end|>\n<|im_start|>assistant\n")
    }
}

@Suite("Fournisseur llama.cpp")
struct LlamaProviderTests {
    @Test func missingFileIsUnavailable() {
        let provider = LlamaProvider(configuration: LlamaConfiguration(modelURL: URL(filePath: "/nope/model.gguf")))
        #expect(provider.availability() == .unavailable(reasonKey: "llama.unavailable.missing"))
        #expect(provider.id == "llama:model.gguf")
        #expect(provider.displayName == "model")
    }

    @Test func nonGGUFIsUnavailable() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "faux.gguf")
        try Data("pas un modèle".utf8).write(to: url)
        let provider = LlamaProvider(configuration: LlamaConfiguration(modelURL: url))
        #expect(provider.availability() == .unavailable(reasonKey: "llama.unavailable.notGGUF"))
    }

    @Test func streamReportsUnavailability() async {
        let provider = LlamaProvider(configuration: LlamaConfiguration(modelURL: URL(filePath: "/nope/model.gguf")))
        await #expect(throws: AIProviderError.self) {
            for try await _ in provider.stream(AIRequest(instructions: "", prompt: "Salut")) {}
        }
    }

    @Test func corruptGGUFFailsToLoadCleanly() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "abime.gguf")
        try (Data("GGUF".utf8) + Data(repeating: 0, count: 256)).write(to: url)
        let provider = LlamaProvider(configuration: LlamaConfiguration(modelURL: url, contextSize: 512, gpuLayers: 0))
        #expect(provider.availability() == .available)
        await #expect(throws: (any Error).self) {
            try await provider.preload()
        }
    }
}

/// Essai de bout en bout avec un vrai modèle : lancé seulement si la variable
/// BC_LLAMA_MODEL pointe vers un fichier .gguf (ex. Qwen2.5 0.5B Instruct).
@Suite("Génération llama.cpp réelle", .enabled(if: ProcessInfo.processInfo.environment["BC_LLAMA_MODEL"] != nil))
struct LlamaGenerationTests {
    @Test func generatesText() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["BC_LLAMA_MODEL"])
        let provider = LlamaProvider(configuration: LlamaConfiguration(modelURL: URL(filePath: path), contextSize: 2048))
        #expect(provider.availability() == .available)
        let request = AIRequest(instructions: "Réponds en un seul mot.", prompt: "Quelle est la capitale de la France ?",
                                temperature: 0, maximumResponseTokens: 16)
        var last = ""
        var updates = 0
        for try await text in provider.stream(request) {
            #expect(text.hasPrefix(last))
            last = text
            updates += 1
        }
        #expect(updates > 0)
        #expect(last.localizedCaseInsensitiveContains("paris"))
    }

    @Test func cancellationStopsEarly() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["BC_LLAMA_MODEL"])
        let provider = LlamaProvider(configuration: LlamaConfiguration(modelURL: URL(filePath: path), contextSize: 2048))
        let request = AIRequest(instructions: "", prompt: "Écris une très longue histoire.", maximumResponseTokens: 400)
        var updates = 0
        for try await _ in provider.stream(request) {
            updates += 1
            if updates == 3 { break }
        }
        #expect(updates == 3)
        // Le moteur doit être de nouveau libre juste après.
        let again = AIRequest(instructions: "", prompt: "Dis bonjour.", temperature: 0, maximumResponseTokens: 4)
        var got = ""
        for try await text in provider.stream(again) { got = text }
        #expect(!got.isEmpty)
    }
}

@Suite("Choix du moteur d'IA")
struct ProviderChoiceTests {
    @Test func appleIsTheDefaultID() {
        #expect(ProviderChoice.appleID == "apple-intelligence")
        #expect(ProviderChoice.modelFileName(in: ProviderChoice.appleID) == nil)
        #expect(ProviderChoice.modelFileName(in: "llama:") == nil)
    }

    @Test func installedModelRoundTrips() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ModelLibrary(directory: folder)
        let url = folder.appending(path: "petit-Q4_K_M.gguf")
        try (Data("GGUF".utf8) + Data(repeating: 0, count: 64)).write(to: url)
        let model = try #require(library.model(named: "petit-Q4_K_M.gguf"))

        let id = ProviderChoice.id(for: model)
        #expect(id == "llama:petit-Q4_K_M.gguf")
        #expect(ProviderChoice.modelFileName(in: id) == model.id)
        let provider = ProviderChoice.provider(for: id, library: library)
        #expect(provider is LlamaProvider)
        #expect(provider.id == id)
    }

    @Test func missingModelFallsBackToApple() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ModelLibrary(directory: folder)
        #expect(ProviderChoice.localProvider(for: "llama:disparu.gguf", library: library) == nil)
        #expect(ProviderChoice.provider(for: "llama:disparu.gguf", library: library).id == ProviderChoice.appleID)
        #expect(ProviderChoice.provider(for: "inconnu", library: library).id == ProviderChoice.appleID)
    }

    @Test func contextSizeIsChosenAndClamped() throws {
        let catalog = try #require(ModelCatalog.models.first)
        #expect(LlamaProvider.contextSize(for: catalog) == min(catalog.contextSize, 8192))
        #expect(LlamaProvider.contextSize(for: catalog, requested: 2048) == 2048)
        #expect(LlamaProvider.contextSize(for: catalog, requested: 10_000_000) == catalog.contextSize)
        #expect(LlamaProvider.contextSize(for: catalog, requested: 100) == 512)
        #expect(LlamaProvider.contextSize(for: nil) == 4096)
        #expect(LlamaProvider.contextSize(for: nil, requested: 0) == 4096)
    }

    @Test func serverIsChosenFirstAndGetsItsKey() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ModelLibrary(directory: folder)
        let server = AIServer(id: "s1", model: "llama3", contextSize: 16384)
        var askedFor: [String] = []
        let provider = ProviderChoice.provider(for: server.providerID, library: library, servers: [server],
                                               apiKey: { askedFor.append($0); return "cle" })
        let chosen = try #require(provider as? OpenAICompatibleProvider)
        #expect(chosen.id == "server:s1")
        #expect(chosen.contextSize == 16384)
        #expect(askedFor == ["s1"])
        // Serveur supprimé : on revient à Apple Intelligence.
        #expect(ProviderChoice.provider(for: "server:disparu", library: library, servers: [server],
                                        apiKey: { _ in nil }).id == ProviderChoice.appleID)
    }

    @Test func providerChoicePassesContextSize() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ModelLibrary(directory: folder)
        let url = folder.appending(path: "petit-Q4_K_M.gguf")
        try (Data("GGUF".utf8) + Data(repeating: 0, count: 64)).write(to: url)
        let provider = try #require(ProviderChoice.localProvider(for: "llama:petit-Q4_K_M.gguf",
                                                                 library: library, contextSize: 2048))
        #expect(provider.contextSize == 2048)
        #expect(ProviderChoice.provider(for: provider.id, library: library, contextSize: 1024).contextSize == 1024)
    }
}

@Suite("Moteur MLX")
struct MLXTests {
    private func makeMLXFolder(in folder: URL, name: String) throws -> URL {
        let url = folder.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: url.appending(path: "config.json"))
        try Data(repeating: 0, count: 64).write(to: url.appending(path: "model.safetensors"))
        return url
    }

    @Test func mlxFolderGetsItsOwnID() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ModelLibrary(directory: folder)
        _ = try makeMLXFolder(in: folder, name: "mlx-community--Petit-4bit")
        let model = try #require(library.model(named: "mlx-community--Petit-4bit"))
        #expect(model.format == .mlx)

        let id = ProviderChoice.id(for: model)
        #expect(id == "mlx:mlx-community--Petit-4bit")
        #expect(ProviderChoice.modelFileName(in: id) == model.id)
        #expect(ProviderChoice.modelFileName(in: "mlx:") == nil)
        let provider = ProviderChoice.provider(for: id, library: library)
        #expect(provider is MLXProvider)
        #expect(provider.id == id)
        // Un identifiant « llama: » ne doit pas ouvrir un dossier MLX.
        #expect(ProviderChoice.localProvider(for: "llama:mlx-community--Petit-4bit", library: library) == nil)
    }

    @Test func availabilityNeedsTheRuntime() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try makeMLXFolder(in: folder, name: "m")
        let provider = MLXProvider(modelURL: url)
        #expect(provider.availability(runtimeInstalled: false) == .unavailable(reasonKey: "mlx.unavailable.runtime"))
        #expect(provider.availability(runtimeInstalled: true) == .available)
        let gone = MLXProvider(modelURL: folder.appending(path: "absent"))
        #expect(gone.availability(runtimeInstalled: true) == .unavailable(reasonKey: "mlx.unavailable.missing"))
    }

    @Test func runtimeDetection() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!MLXRuntime.isInstalled(at: folder))
        try FileManager.default.createDirectory(at: folder.appending(path: "mlx_lm"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appending(path: "mlx"), withIntermediateDirectories: true)
        try Data().write(to: folder.appending(path: "mlx_lm/__init__.py"))
        #expect(MLXRuntime.isInstalled(at: folder))
        #expect(MLXRuntime.workerScript != nil)
    }

    @Test func lineBufferSplitsLines() {
        let buffer = LineBuffer()
        #expect(buffer.append(Data("un\ndeu".utf8)) == ["un"])
        #expect(buffer.append(Data("x\ntrois\n".utf8)) == ["deux", "trois"])
        #expect(buffer.append(Data("fin".utf8)).isEmpty)
        #expect(buffer.flush() == ["fin"])
        #expect(buffer.tail.contains("trois"))
    }
}

/// BC_MLX_MODEL pointe vers un dossier MLX ; le moteur MLX doit être installé.
@Suite("Génération MLX réelle", .enabled(if: ProcessInfo.processInfo.environment["BC_MLX_MODEL"] != nil && MLXRuntime.isInstalled))
struct MLXGenerationTests {
    @Test func generatesAndStops() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["BC_MLX_MODEL"])
        let provider = MLXProvider(modelURL: URL(filePath: path))
        #expect(provider.availability() == .available)
        let request = AIRequest(instructions: "Réponds en un mot.", prompt: "Capitale de la France ?",
                                maximumResponseTokens: 16)
        var got = ""
        for try await text in provider.stream(request) { got = text }
        #expect(got.localizedCaseInsensitiveContains("paris"))

        // Arrêt en cours de route, puis une nouvelle demande fonctionne encore.
        let long = AIRequest(instructions: "", prompt: "Compte de 1 à 500.", maximumResponseTokens: 400)
        var count = 0
        for try await _ in provider.stream(long) {
            count += 1
            if count == 3 { break }
        }
        var again = ""
        for try await text in provider.stream(request) { again = text }
        #expect(!again.isEmpty)
        MLXRuntime.unload()
    }
}
