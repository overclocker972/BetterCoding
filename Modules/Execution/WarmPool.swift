public import Foundation
import Darwin
import os

/// Réserve de processus Python « chauds » : lancés à l'avance, numpy et matplotlib
/// déjà importés, ils attendent leur code sur stdin.
///
/// Une exécution Live qui importe matplotlib démarre ainsi ~0,3 s plus tôt. La
/// réserve garde au plus **un** processus par couple (interpréteur, mode sûr) ;
/// chaque exécution consomme le sien et en relance un autre en arrière-plan.
/// Quand l'app se ferme, stdin se ferme aussi : le processus en attente s'arrête seul.
public final class WarmPool: Sendable {
    struct Key: Hashable, Sendable {
        let interpreter: String
        let safeMode: Bool
    }

    /// Processus en attente et son dossier temporaire.
    struct Idle: Sendable {
        let process: SpawnedProcess
        let scratch: URL
    }

    private let idle = OSAllocatedUnfairLock<[Key: Idle]>(initialState: [:])

    public init() {}

    deinit {
        for entry in idle.withLock({ $0.values }) { Self.discard(entry) }
    }

    /// Retire le processus prêt pour cette clé, s'il est toujours vivant.
    func take(_ key: Key) -> Idle? {
        guard let entry = idle.withLock({ $0.removeValue(forKey: key) }) else { return nil }
        var status: Int32 = 0
        guard waitpid(entry.process.pid, &status, WNOHANG) == 0 else {
            // Mort pendant l'attente (préchargement raté…) : déjà récupéré par waitpid.
            Self.release(entry)
            return nil
        }
        return entry
    }

    /// Indique s'il faut préparer un processus pour cette clé.
    func isEmpty(_ key: Key) -> Bool {
        idle.withLock { $0[key] == nil }
    }

    /// Range un processus prêt. Si la place est déjà prise, le nouveau venu est arrêté.
    func put(_ key: Key, _ entry: Idle) {
        let stored = idle.withLock { slots -> Bool in
            guard slots[key] == nil else { return false }
            slots[key] = entry
            return true
        }
        if !stored { Self.discard(entry) }
    }

    /// Nombre de processus en attente (tests).
    var count: Int { idle.withLock { $0.count } }

    /// Arrête un processus en attente et libère ce qu'il occupe.
    static func discard(_ entry: Idle) {
        ProcessSpawner.killGroup(entry.process.pid)
        var status: Int32 = 0
        while waitpid(entry.process.pid, &status, 0) == -1 && errno == EINTR {}
        release(entry)
    }

    private static func release(_ entry: Idle) {
        let process = entry.process
        for fd in [process.stdout, process.stderr, process.proto] + (process.stdin.map { [$0] } ?? []) {
            close(fd)
        }
        try? FileManager.default.removeItem(at: entry.scratch)
    }
}
