public import Darwin
public import Core
import Foundation

/// Prend des mesures successives et calcule les écarts entre deux mesures
/// (le processeur et l'énergie ne se lisent qu'en cumul depuis le démarrage).
public struct ResourceSampler: Sendable {
    /// Processus de l'app : ses descendants forment le groupe « code ».
    public let rootPID: pid_t
    private let processorCount: Int
    private let tokenMeter: TokenRateMeter?
    private var lastTicks: CPUTicks?
    private var lastTime: UInt64?
    private var lastProcesses: [pid_t: ProcessSample] = [:]

    public init(rootPID: pid_t = getpid(), tokenMeter: TokenRateMeter? = .shared) {
        self.rootPID = rootPID
        self.processorCount = max(1, ProcessInfo.processInfo.activeProcessorCount)
        self.tokenMeter = tokenMeter
    }

    /// Mesure tout. La toute première mesure ne connaît pas encore les écarts :
    /// processeur et puissance y valent 0.
    public mutating func sample() -> MetricsSnapshot {
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = lastTime.map { now > $0 ? now - $0 : 0 } ?? 0

        let ticks = SystemProbe.cpuTicks()
        let cpu = zip(ticks, lastTicks).map { $0.usage(since: $1) } ?? 0

        let appSample = SystemProbe.sample(pid: rootPID).map { [$0] } ?? []
        let codeSamples = SystemProbe.descendants(of: rootPID).compactMap(SystemProbe.sample(pid:))
        let hasHistory = lastTime != nil
        let app = Self.usage(of: appSample, previous: lastProcesses, elapsed: elapsed,
                             processors: processorCount, countNewFromZero: false)
        let code = Self.usage(of: codeSamples, previous: lastProcesses, elapsed: elapsed,
                              processors: processorCount, countNewFromZero: hasHistory)

        lastTicks = ticks ?? lastTicks
        lastTime = now
        lastProcesses = Dictionary((appSample + codeSamples).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })

        return MetricsSnapshot(
            date: Date(),
            cpu: cpu,
            gpu: SystemProbe.gpuUtilization(),
            neuralEngineActive: SystemProbe.neuralEngineActive(),
            memoryUsed: SystemProbe.memoryUsed() ?? 0,
            memoryTotal: SystemProbe.memoryTotal,
            memoryPressure: SystemProbe.memoryPressure(),
            thermal: SystemProbe.thermal(),
            app: app,
            code: code,
            tokensPerSecond: tokenMeter?.rate()
        )
    }

    /// Consommation d'un groupe de processus entre deux mesures.
    ///
    /// - Parameters:
    ///   - elapsed: temps écoulé depuis la mesure précédente, en nanosecondes (0 = pas de mesure précédente) ;
    ///   - countNewFromZero: un processus absent de la mesure précédente est né entre-temps :
    ///     tout son cumul compte. Sinon (première mesure), il ne compte pas encore.
    public static func usage(
        of samples: [ProcessSample],
        previous: [pid_t: ProcessSample],
        elapsed: UInt64,
        processors: Int,
        countNewFromZero: Bool
    ) -> ProcessUsage {
        var cpuTime: UInt64 = 0
        var energy: UInt64 = 0
        var measuresEnergy = false
        var memory: UInt64 = 0
        for sample in samples {
            memory += sample.footprint
            if sample.energy > 0 { measuresEnergy = true }
            let before: ProcessSample?
            if let old = previous[sample.pid], old.startTime == sample.startTime {
                before = old
            } else if countNewFromZero {
                before = nil
            } else {
                continue
            }
            cpuTime += sample.cpuTime - min(sample.cpuTime, before?.cpuTime ?? 0)
            energy += sample.energy - min(sample.energy, before?.energy ?? 0)
        }
        guard elapsed > 0 else {
            return ProcessUsage(cpu: 0, memory: memory, power: nil, processCount: samples.count)
        }
        let share = Double(cpuTime) / (Double(elapsed) * Double(max(1, processors)))
        // nanojoules / nanosecondes = watts.
        let power = measuresEnergy ? Double(energy) / Double(elapsed) : nil
        return ProcessUsage(cpu: min(1, share), memory: memory, power: power, processCount: samples.count)
    }
}

private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}
