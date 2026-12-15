public import Foundation

/// Conversation IA enregistrée sur le disque (une par fichier JSON).
///
/// On ne garde que le texte : les propositions de code et les écritures directes
/// dépendent de l'état de l'éditeur au moment de la réponse et ne sont pas rejouées.
public struct StoredConversation: Codable, Identifiable, Equatable, Sendable {
    public struct Message: Codable, Equatable, Sendable {
        public var id: UUID
        /// « user » ou « assistant ».
        public var role: String
        public var text: String
        /// `AITask.rawValue`.
        public var task: String
        public var isError: Bool
        /// « applied » ou « rejected » pour une proposition traitée.
        public var resolution: String?

        public init(id: UUID, role: String, text: String, task: String, isError: Bool = false, resolution: String? = nil) {
            self.id = id
            self.role = role
            self.text = text
            self.task = task
            self.isError = isError
            self.resolution = resolution
        }
    }

    /// Ce que la liste de l'historique affiche (sans charger les messages).
    public struct Summary: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var updated: Date
        public var messageCount: Int
    }

    public var id: UUID
    public var title: String
    public var created: Date
    public var updated: Date
    public var messages: [Message]

    public init(id: UUID = UUID(), title: String, created: Date = .now, updated: Date = .now, messages: [Message]) {
        self.id = id
        self.title = title
        self.created = created
        self.updated = updated
        self.messages = messages
    }

    public var summary: Summary {
        Summary(id: id, title: title, updated: updated, messageCount: messages.count)
    }

    /// Titre tiré de la première question : une ligne, 60 caractères au plus.
    public static func title(from text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 60 else { return trimmed }
        return String(trimmed.prefix(59)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// Conversations IA d'un projet, dans `Application Support/BetterCoding/Conversations/<projet>/`.
///
/// Chaque projet a son dossier ; les fichiers ouverts sans projet partagent le dossier « _general ».
public struct ConversationStore: Sendable {
    public static var defaultBase: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "BetterCoding/Conversations", directoryHint: .isDirectory)
    }

    /// Dossier propre à ce projet : nom lisible + empreinte du chemin complet.
    public static func directory(for projectRoot: URL?, base: URL = defaultBase) -> URL {
        guard let projectRoot else {
            return base.appending(path: "_general", directoryHint: .isDirectory)
        }
        var path = projectRoot.standardizedFileURL.path(percentEncoded: false)
        // « /a/b/ » et « /a/b » désignent le même projet.
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let name = String(projectRoot.lastPathComponent.unicodeScalars.prefix(40).map {
            allowed.contains($0) ? Character($0) : "_"
        })
        return base.appending(path: "\(name)-\(String(hash, radix: 16))", directoryHint: .isDirectory)
    }

    public let directory: URL
    /// Nombre de conversations gardées ; les plus anciennes sont effacées au-delà.
    public var limit: Int

    public init(directory: URL, limit: Int = 50) {
        self.directory = directory
        self.limit = limit
    }

    /// Conversations enregistrées, la plus récente d'abord.
    public func list() -> [StoredConversation.Summary] {
        all().map(\.summary)
    }

    public func load(_ id: UUID) -> StoredConversation? {
        guard let data = try? Data(contentsOf: file(for: id)) else { return nil }
        return try? Self.decoder.decode(StoredConversation.self, from: data)
    }

    /// La conversation la plus récente, pour reprendre là où on s'était arrêté.
    public func latest() -> StoredConversation? {
        all().first
    }

    public func save(_ conversation: StoredConversation) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(conversation)
        try data.write(to: file(for: conversation.id), options: .atomic)
        prune()
    }

    public func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: file(for: id))
    }

    // MARK: - Interne

    private func file(for id: UUID) -> URL {
        directory.appending(path: id.uuidString + ".json")
    }

    private func all() -> [StoredConversation] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? Self.decoder.decode(StoredConversation.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updated > $1.updated }
    }

    private func prune() {
        let conversations = all()
        guard conversations.count > limit else { return }
        for old in conversations.dropFirst(limit) { delete(old.id) }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
