import Foundation

/// Prend les mesures hors du fil principal : les appels système (`proc_pid_rusage`,
/// IOKit, sysctl) ne doivent jamais faire saccader l'interface.
public actor SamplingEngine {
    private var sampler: ResourceSampler

    public init(sampler: ResourceSampler = ResourceSampler()) {
        self.sampler = sampler
    }

    public func sample() -> MetricsSnapshot {
        sampler.sample()
    }

    /// Intervalle effectif : doublé en mode Économie d'énergie pour consommer moins.
    public static func effectiveInterval(base: Int, lowPower: Bool) -> Int {
        let clamped = max(1, base)
        return lowPower ? clamped * 2 : clamped
    }
}
