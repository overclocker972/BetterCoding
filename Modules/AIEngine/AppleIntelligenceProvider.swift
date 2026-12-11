import Foundation
import FoundationModels
import Core

/// Fournisseur d'IA basé sur le modèle d'Apple Intelligence, exécuté sur le Mac.
public struct AppleIntelligenceProvider: AIProvider {
    public init() {}

    public var id: String { "apple-intelligence" }
    public var displayName: String { "Apple Intelligence" }

    public var contextSize: Int {
        let size = SystemLanguageModel.default.contextSize
        return size > 0 ? size : 4096
    }

    public func availability() -> AIAvailability {
        switch AppleIntelligenceStatus.current() {
        case .available: .available
        case .deviceNotEligible: .unavailable(reasonKey: "ai.unavailable.device")
        case .notEnabled: .unavailable(reasonKey: "ai.unavailable.disabled")
        case .modelNotReady: .unavailable(reasonKey: "ai.unavailable.notReady")
        case .unavailable: .unavailable(reasonKey: "ai.unavailable.other")
        }
    }

    public func stream(_ request: AIRequest) -> AsyncThrowingStream<String, any Error> {
        let availability = availability()
        return AsyncThrowingStream { continuation in
            if case .unavailable(let key) = availability {
                continuation.finish(throwing: AIProviderError.unavailable(reasonKey: key))
                return
            }
            let task = Task {
                do {
                    var tools: [any Tool] = []
                    if let root = request.projectRoot {
                        let sandbox = ProjectSandbox(root: root)
                        tools = [ReadFileTool(sandbox: sandbox), ListFilesTool(sandbox: sandbox)]
                    }
                    let session = LanguageModelSession(tools: tools, instructions: request.instructions)
                    let options = GenerationOptions(
                        temperature: request.temperature,
                        maximumResponseTokens: request.maximumResponseTokens
                    )
                    var lastTokens = 0
                    for try await snapshot in session.streamResponse(to: request.prompt, options: options) {
                        try Task.checkCancellation()
                        let text = snapshot.content
                        let tokens = TokenEstimator.estimate(text)
                        if tokens > lastTokens {
                            TokenRateMeter.shared.record(tokens: tokens - lastTokens)
                            lastTokens = tokens
                        }
                        continuation.yield(text)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.translate(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Traduit les erreurs de FoundationModels en erreurs communes.
    static func translate(_ error: any Error) -> any Error {
        if let error = error as? AIProviderError { return error }
        if #available(macOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return AIProviderError.contextTooLarge
            case .guardrailViolation, .refusal: return AIProviderError.refused
            case .unsupportedLanguageOrLocale: return AIProviderError.unsupportedLanguage
            default: return AIProviderError.other(error.localizedDescription)
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return AIProviderError.contextTooLarge
            case .guardrailViolation, .refusal: return AIProviderError.refused
            case .unsupportedLanguageOrLocale: return AIProviderError.unsupportedLanguage
            case .assetsUnavailable: return AIProviderError.unavailable(reasonKey: "ai.unavailable.notReady")
            default: return AIProviderError.other(error.localizedDescription)
            }
        }
        return AIProviderError.other(error.localizedDescription)
    }
}

// MARK: - Outils (lecture seule, confinés au projet)

/// Lit un fichier texte du projet ouvert.
struct ReadFileTool: Tool {
    typealias Arguments = GeneratedContent
    let sandbox: ProjectSandbox

    let name = "readFile"
    let description = "Read a text file of the open project. Paths are relative to the project folder."

    var parameters: GenerationSchema {
        GenerationSchema(
            type: GeneratedContent.self,
            description: "File to read",
            properties: [
                GenerationSchema.Property(
                    name: "path",
                    description: "Path relative to the project folder, e.g. src/main.py",
                    type: String.self,
                    guides: [GenerationGuide<String>]()
                ),
            ]
        )
    }

    func call(arguments: GeneratedContent) async throws -> String {
        let path = (try? arguments.value(String.self, forProperty: "path")) ?? ""
        do {
            return try sandbox.readText(path)
        } catch let failure as ProjectSandbox.Failure {
            return Self.describe(failure)
        }
    }

    static func describe(_ failure: ProjectSandbox.Failure) -> String {
        switch failure {
        case .outsideProject(let path): "Refused: \(path) is outside the project."
        case .notFound(let path): "Not found: \(path)"
        case .notText(let path): "Not a text file: \(path)"
        }
    }
}

/// Liste le contenu d'un dossier du projet ouvert.
struct ListFilesTool: Tool {
    typealias Arguments = GeneratedContent
    let sandbox: ProjectSandbox

    let name = "listFiles"
    let description = "List the files and folders of a folder of the open project (folders end with /)."

    var parameters: GenerationSchema {
        GenerationSchema(
            type: GeneratedContent.self,
            description: "Folder to list",
            properties: [
                GenerationSchema.Property(
                    name: "folder",
                    description: "Folder relative to the project, empty for the project root",
                    type: String?.self,
                    guides: [GenerationGuide<String>]()
                ),
            ]
        )
    }

    func call(arguments: GeneratedContent) async throws -> String {
        let folder = ((try? arguments.value(String?.self, forProperty: "folder")) ?? nil) ?? ""
        do {
            let items = try sandbox.list(folder)
            return items.isEmpty ? "(empty)" : items.joined(separator: "\n")
        } catch let failure as ProjectSandbox.Failure {
            return ReadFileTool.describe(failure)
        }
    }
}
