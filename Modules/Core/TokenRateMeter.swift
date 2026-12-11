import Synchronization

/// Compte les jetons produits par l'IA pour afficher un débit (jetons par seconde).
///
/// Les moteurs IA appellent `record(tokens:)` à chaque morceau généré ; le moniteur
/// lit `rate()`. Utilisable depuis n'importe quel fil.
public final class TokenRateMeter: Sendable {
    public static let shared = TokenRateMeter()

    private struct Event {
        var time: ContinuousClock.Instant
        var tokens: Int
    }

    private let events = Mutex<[Event]>([])
    /// Au-delà, une génération est considérée comme terminée.
    public let window: Duration

    public init(window: Duration = .seconds(3)) {
        self.window = window
    }

    public func record(tokens: Int, at time: ContinuousClock.Instant = .now) {
        guard tokens > 0 else { return }
        let window = window
        events.withLock { list in
            list.append(Event(time: time, tokens: tokens))
            list.removeAll { time - $0.time > window }
        }
    }

    /// Débit récent, ou `nil` si rien n'a été généré dans la fenêtre.
    ///
    /// Calculé entre le premier et le dernier morceau de la fenêtre : les jetons du
    /// premier morceau ne comptent pas (ils ont été produits avant le début de la mesure).
    public func rate(at now: ContinuousClock.Instant = .now) -> Double? {
        let window = window
        return events.withLock { list -> Double? in
            let recent = list.filter { now - $0.time <= window }
            guard let first = recent.first, let last = recent.last, recent.count >= 2 else { return nil }
            let span = last.time - first.time
            let seconds = Double(span.components.seconds) + Double(span.components.attoseconds) / 1e18
            guard seconds > 0 else { return nil }
            let tokens = recent.dropFirst().reduce(0) { $0 + $1.tokens }
            return Double(tokens) / seconds
        }
    }

    public func reset() {
        events.withLock { $0.removeAll() }
    }
}
