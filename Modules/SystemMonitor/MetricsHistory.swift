/// Les dernières mesures, pour tracer de petites courbes. Taille fixe : la plus
/// ancienne mesure part quand une nouvelle arrive.
public struct MetricsHistory: Sendable, Equatable {
    public let capacity: Int
    public private(set) var snapshots: [MetricsSnapshot] = []

    public init(capacity: Int = 60) {
        self.capacity = max(1, capacity)
    }

    public mutating func append(_ snapshot: MetricsSnapshot) {
        snapshots.append(snapshot)
        if snapshots.count > capacity {
            snapshots.removeFirst(snapshots.count - capacity)
        }
    }

    public mutating func removeAll() { snapshots.removeAll() }

    public var latest: MetricsSnapshot? { snapshots.last }

    /// Une série de valeurs (0 à 1 de préférence), de la plus ancienne à la plus récente.
    public func series(_ value: (MetricsSnapshot) -> Double?) -> [Double] {
        snapshots.compactMap(value)
    }
}
