import Foundation
import Testing
@testable import LocalModels

/// Dossier temporaire propre à chaque test.
private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "bc-models-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Faux fichier GGUF (en-tête « GGUF » puis des octets).
private func makeGGUF(in folder: URL, name: String, bytes: Int = 64) throws -> URL {
    let url = folder.appending(path: name)
    try (Data("GGUF".utf8) + Data(repeating: 1, count: bytes)).write(to: url)
    return url
}

@Suite("Catalogue des modèles")
struct ModelCatalogTests {
    @Test func detectsQuantizationInFileName() {
        #expect(Quantization.detect(in: "Qwen2.5-Coder-3B-Instruct-Q4_K_M.gguf") == .q4KM)
        #expect(Quantization.detect(in: "model-q5_k_m.gguf") == .q5KM)
        #expect(Quantization.detect(in: "model-Q8_0.gguf") == .q8)
        #expect(Quantization.detect(in: "model-f16.gguf") == nil)
    }

    @Test func quantizationsAreOrderedBySize() {
        #expect(Quantization.allCases.sorted() == [.q4KM, .q5KM, .q8])
    }

    @Test func buildsFileNamesAndDownloadURLs() throws {
        let model = try #require(ModelCatalog.models.first { $0.id == "qwen2.5-coder-3b" })
        #expect(model.fileName(.q4KM) == "Qwen2.5-Coder-3B-Instruct-Q4_K_M.gguf")
        #expect(model.downloadURL(.q4KM).absoluteString
            == "https://huggingface.co/bartowski/Qwen2.5-Coder-3B-Instruct-GGUF/resolve/main/Qwen2.5-Coder-3B-Instruct-Q4_K_M.gguf")
        #expect(ModelCatalog.model(forFileName: "Qwen2.5-Coder-3B-Instruct-Q8_0.gguf") == model)
        #expect(ModelCatalog.model(forFileName: "autre.gguf") == nil)
    }

    @Test func estimatesFileSize() throws {
        let model = try #require(ModelCatalog.models.first { $0.id == "qwen2.5-coder-7b" })
        let size = Double(model.estimatedFileSize(.q4KM)) / 1_000_000_000
        #expect(size > 4.3 && size < 4.9)
        #expect(model.estimatedFileSize(.q8) > model.estimatedFileSize(.q4KM))
    }

    @Test func catalogIdsAreUnique() {
        #expect(Set(ModelCatalog.models.map(\.id)).count == ModelCatalog.models.count)
    }
}

@Suite("Bibliothèque des modèles")
struct ModelLibraryTests {
    @Test func detectsGGUFByExtensionAndHeader() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = try makeGGUF(in: folder, name: "a.gguf")
        let wrongHeader = folder.appending(path: "b.gguf")
        try Data("NOPE1234".utf8).write(to: wrongHeader)
        let wrongExtension = try makeGGUF(in: folder, name: "c.bin")
        #expect(ModelLibrary.format(of: good) == .gguf)
        #expect(ModelLibrary.format(of: wrongHeader) == nil)
        #expect(ModelLibrary.format(of: wrongExtension) == nil)
    }

    @Test func detectsMLXFolder() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mlx = folder.appending(path: "Qwen-mlx")
        try FileManager.default.createDirectory(at: mlx, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: mlx.appending(path: "config.json"))
        #expect(ModelLibrary.format(of: mlx) == nil)
        try Data(repeating: 0, count: 100).write(to: mlx.appending(path: "model.safetensors"))
        #expect(ModelLibrary.format(of: mlx) == .mlx)
        #expect(ModelLibrary.size(of: mlx) == 102)
    }

    @Test func importsListsAndDeletes() throws {
        let source = try temporaryDirectory()
        let libraryFolder = try temporaryDirectory().appending(path: "Models")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: libraryFolder.deletingLastPathComponent())
        }
        let library = ModelLibrary(directory: libraryFolder)
        #expect(library.installed().isEmpty)

        let small = try makeGGUF(in: source, name: "Qwen2.5-Coder-1.5B-Instruct-Q4_K_M.gguf", bytes: 10)
        let big = try makeGGUF(in: source, name: "perso.gguf", bytes: 500)
        try library.importModel(at: big)
        let imported = try library.importModel(at: small)
        #expect(imported.displayName == "Qwen2.5 Coder 1.5B")
        #expect(imported.quantization == .q4KM)

        // Un téléchargement en cours ne doit pas apparaître.
        try Data("GGUF".utf8).write(to: libraryFolder.appending(path: "x.gguf.part"))

        #expect(library.installed().map(\.id) == ["Qwen2.5-Coder-1.5B-Instruct-Q4_K_M.gguf", "perso.gguf"])
        #expect(library.totalSize() == 14 + 504)

        #expect(throws: ModelLibrary.Failure.alreadyInstalled("perso.gguf")) { try library.importModel(at: big) }
        let notAModel = source.appending(path: "notes.txt")
        try Data("bonjour".utf8).write(to: notAModel)
        #expect(throws: ModelLibrary.Failure.notAModel) { try library.importModel(at: notAModel) }

        try library.delete(try #require(library.model(named: "perso.gguf")))
        #expect(library.installed().map(\.id) == ["Qwen2.5-Coder-1.5B-Instruct-Q4_K_M.gguf"])
    }

    @Test func refusesToDeleteOutsideTheLibrary() throws {
        let outside = try temporaryDirectory()
        let libraryFolder = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: outside)
            try? FileManager.default.removeItem(at: libraryFolder)
        }
        let file = try makeGGUF(in: outside, name: "garde.gguf")
        try ModelLibrary(directory: libraryFolder).delete(InstalledModel(url: file, format: .gguf, sizeOnDisk: 68))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite("Compatibilité avec le Mac")
struct ModelCompatibilityTests {
    private let gigabyte: Int64 = 1_073_741_824

    @Test func verdictsFollowMemoryShare() {
        let ram = 8 * gigabyte
        #expect(ModelCompatibility.fit(memory: 3 * gigabyte, physicalMemory: ram) == .comfortable)
        #expect(ModelCompatibility.fit(memory: 5 * gigabyte, physicalMemory: ram) == .tight)
        #expect(ModelCompatibility.fit(memory: 7 * gigabyte, physicalMemory: ram) == .tooLarge)
    }

    @Test func estimateGrowsWithContextAndSize() {
        let base = ModelCompatibility.estimatedMemory(fileSize: 2 * gigabyte, contextSize: 4096)
        #expect(base > 2 * gigabyte)
        #expect(ModelCompatibility.estimatedMemory(fileSize: 2 * gigabyte, contextSize: 16384) > base)
        #expect(ModelCompatibility.estimatedMemory(fileSize: 4 * gigabyte, contextSize: 4096) > base + 2 * gigabyte)
    }

    @Test func sevenBillionModelIsTooLargeOnEightGigabytes() throws {
        let model = try #require(ModelCatalog.models.first { $0.id == "qwen2.5-coder-7b" })
        let memory = ModelCompatibility.estimatedMemory(fileSize: model.estimatedFileSize(.q4KM), contextSize: model.contextSize)
        #expect(ModelCompatibility.fit(memory: memory, physicalMemory: 8 * gigabyte) == .tooLarge)
        #expect(ModelCompatibility.fit(memory: memory, physicalMemory: 16 * gigabyte) == .comfortable)
    }

    @Test func recommendsTheBestQuantizationThatFits() throws {
        let small = try #require(ModelCatalog.models.first { $0.id == "qwen2.5-coder-1.5b" })
        #expect(ModelCompatibility.recommendedQuantization(for: small, physicalMemory: 16 * gigabyte) == .q8)
        let large = try #require(ModelCatalog.models.first { $0.id == "qwen2.5-coder-7b" })
        #expect(ModelCompatibility.recommendedQuantization(for: large, physicalMemory: 8 * gigabyte) == .q4KM)
    }
}
