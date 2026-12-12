public import Foundation

/// Étape d'un téléchargement de modèle.
public enum DownloadEvent: Sendable, Equatable {
    /// Octets reçus (en comptant ceux d'un essai précédent) et taille totale si connue.
    case progress(received: Int64, total: Int64?)
    /// Le modèle est vérifié et rangé dans la bibliothèque.
    case finished(InstalledModel)
}

public enum DownloadError: Error, Equatable, Sendable {
    /// Le serveur a répondu par une erreur (404, 401…).
    case httpStatus(Int)
    /// Le fichier reçu n'est pas un modèle GGUF (page d'erreur, fichier tronqué…).
    case notAModel
    /// Pas assez de place sur le disque.
    case notEnoughSpace(needed: Int64, available: Int64)
    /// Un modèle du même nom est déjà installé.
    case alreadyInstalled(String)
    /// La connexion s'est fermée avant la fin du fichier (on pourra reprendre).
    case incomplete(received: Int64, expected: Int64)
}

/// Télécharge des modèles GGUF (Hugging Face) dans la bibliothèque.
///
/// Les octets arrivent dans `<nom>.gguf.part`. Si le téléchargement est interrompu
/// (annulation, coupure réseau, fermeture de l'app), le suivant reprend là où il s'était
/// arrêté grâce à l'en-tête HTTP `Range`. Le fichier n'est renommé qu'une fois complet et
/// vérifié.
public struct ModelDownloader: Sendable {
    public let library: ModelLibrary
    /// Vérifie que le fichier reçu est un GGUF (désactivé pour les fichiers d'un modèle MLX).
    public let checksGGUF: Bool
    private let makeConfiguration: @Sendable () -> URLSessionConfiguration

    public init(library: ModelLibrary = .shared, checksGGUF: Bool = true,
                configuration: @escaping @Sendable () -> URLSessionConfiguration = { .default }) {
        self.library = library
        self.checksGGUF = checksGGUF
        self.makeConfiguration = configuration
    }

    /// Fichier temporaire d'un téléchargement.
    public func partialURL(for fileName: String) -> URL {
        library.directory.appending(path: Self.safeName(fileName) + ".part")
    }

    /// Octets déjà reçus lors d'un essai précédent (0 s'il n'y en a pas).
    public func partialSize(for fileName: String) -> Int64 {
        ModelLibrary.size(of: partialURL(for: fileName))
    }

    /// Oublie un téléchargement interrompu.
    public func discardPartial(for fileName: String) {
        try? FileManager.default.removeItem(at: partialURL(for: fileName))
    }

    /// Télécharge `url` sous le nom `fileName`. Arrêter d'écouter le flux annule le
    /// téléchargement (le fichier partiel est gardé pour reprendre plus tard).
    public func download(from url: URL, fileName: String) -> AsyncThrowingStream<DownloadEvent, any Error> {
        let name = Self.safeName(fileName)
        let target = library.directory.appending(path: name)
        let partial = partialURL(for: name)
        let configuration = makeConfiguration()
        let checksGGUF = checksGGUF
        return AsyncThrowingStream { continuation in
            if FileManager.default.fileExists(atPath: target.path) {
                continuation.finish(throwing: DownloadError.alreadyInstalled(name))
                return
            }
            let job = DownloadJob(url: url, partial: partial, target: target, checksGGUF: checksGGUF,
                                  continuation: continuation)
            continuation.onTermination = { _ in job.cancel() }
            job.start(configuration: configuration)
        }
    }

    /// Ne garde que le dernier élément du nom : pas de `../` possible.
    static func safeName(_ fileName: String) -> String {
        let name = (fileName as NSString).lastPathComponent
        return name.isEmpty || name == "." || name == ".." ? "model.gguf" : name
    }
}

/// Un téléchargement en cours (délégué de `URLSession`, appelé sur une file série).
private final class DownloadJob: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let partial: URL
    private let target: URL
    private let checksGGUF: Bool
    private let continuation: AsyncThrowingStream<DownloadEvent, any Error>.Continuation

    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var cancelled = false

    // Utilisés seulement depuis la file du délégué.
    private var handle: FileHandle?
    private var alreadyOnDisk: Int64 = 0
    private var received: Int64 = 0
    private var total: Int64?
    private var lastReported: Int64 = 0
    /// Erreur décidée en lisant la réponse (la tâche est alors annulée).
    private var failure: (any Error)?
    /// Le serveur dit que le fichier partiel est déjà complet (416).
    private var alreadyComplete = false

    /// Fréquence des événements de progression.
    private static let reportStep: Int64 = 512 * 1024

    init(url: URL, partial: URL, target: URL, checksGGUF: Bool,
         continuation: AsyncThrowingStream<DownloadEvent, any Error>.Continuation) {
        self.url = url
        self.partial = partial
        self.target = target
        self.checksGGUF = checksGGUF
        self.continuation = continuation
    }

    func start(configuration: URLSessionConfiguration) {
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fileManager.fileExists(atPath: partial.path) {
                fileManager.createFile(atPath: partial.path, contents: nil)
            }
            alreadyOnDisk = ModelLibrary.size(of: partial)
        } catch {
            continuation.finish(throwing: error)
            return
        }

        var request = URLRequest(url: url)
        if alreadyOnDisk > 0 {
            request.setValue("bytes=\(alreadyOnDisk)-", forHTTPHeaderField: "Range")
        }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        lock.lock()
        let stop = cancelled
        self.session = session
        self.task = task
        lock.unlock()
        if stop {
            session.invalidateAndCancel()
            return
        }
        task.resume()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = task
        lock.unlock()
        task?.cancel()
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Hugging Face redirige vers son CDN : on garde la demande de reprise.
        var request = request
        if let range = task.originalRequest?.value(forHTTPHeaderField: "Range") {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        do {
            switch status {
            case 206:
                received = alreadyOnDisk
                total = Self.totalFromContentRange(response) ?? Self.expected(response).map { $0 + alreadyOnDisk }
                handle = try FileHandle(forWritingTo: partial)
                try handle?.seekToEnd()
            case 200:
                // Le serveur ignore la reprise : on repart de zéro.
                received = 0
                total = Self.expected(response)
                handle = try FileHandle(forWritingTo: partial)
                try handle?.truncate(atOffset: 0)
            case 416 where alreadyOnDisk > 0:
                alreadyComplete = true
                completionHandler(.cancel)
                return
            default:
                failure = DownloadError.httpStatus(status)
                completionHandler(.cancel)
                return
            }
            if let total {
                let needed = total - received
                let available = Self.availableSpace(at: partial.deletingLastPathComponent())
                if let available, needed > available {
                    failure = DownloadError.notEnoughSpace(needed: needed, available: available)
                    completionHandler(.cancel)
                    return
                }
            }
        } catch {
            failure = error
            completionHandler(.cancel)
            return
        }
        lastReported = received
        continuation.yield(.progress(received: received, total: total))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle?.write(contentsOf: data)
        } catch {
            failure = error
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        if received - lastReported >= Self.reportStep {
            lastReported = received
            continuation.yield(.progress(received: received, total: total))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        try? handle?.close()
        handle = nil
        session.finishTasksAndInvalidate()

        if let failure {
            continuation.finish(throwing: failure)
            return
        }
        if let error, !alreadyComplete {
            continuation.finish(throwing: error)
            return
        }
        do {
            continuation.yield(.progress(received: ModelLibrary.size(of: partial), total: total))
            continuation.yield(.finished(try finalize()))
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    // MARK: - Fin

    /// Vérifie l'en-tête GGUF puis renomme le fichier partiel.
    private func finalize() throws -> InstalledModel {
        let fileManager = FileManager.default
        let size = ModelLibrary.size(of: partial)
        if let total, size < total { throw DownloadError.incomplete(received: size, expected: total) }
        guard !checksGGUF || Self.hasGGUFHeader(partial) else {
            try? fileManager.removeItem(at: partial)
            throw DownloadError.notAModel
        }
        guard !fileManager.fileExists(atPath: target.path) else {
            throw DownloadError.alreadyInstalled(target.lastPathComponent)
        }
        try fileManager.moveItem(at: partial, to: target)
        // Pour un fichier d'un modèle MLX, le format décrit le modèle entier dont il fait partie.
        return InstalledModel(url: target.standardizedFileURL, format: checksGGUF ? .gguf : .mlx, sizeOnDisk: size)
    }

    private static func hasGGUFHeader(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data("GGUF".utf8)
    }

    private static func expected(_ response: URLResponse) -> Int64? {
        response.expectedContentLength > 0 ? response.expectedContentLength : nil
    }

    /// `Content-Range: bytes 100-999/1000` → 1000.
    static func totalFromContentRange(_ response: URLResponse) -> Int64? {
        guard let value = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"),
              let slash = value.lastIndex(of: "/") else { return nil }
        return Int64(value[value.index(after: slash)...])
    }

    private static func availableSpace(at folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}
