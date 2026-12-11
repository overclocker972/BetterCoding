import Testing
import Darwin
import Core
@testable import SystemMonitor

@Suite("Historique des mesures")
struct MetricsHistoryTests {
    @Test func keepsOnlyTheLastMeasurements() {
        var history = MetricsHistory(capacity: 3)
        for value in 1...5 {
            history.append(MetricsSnapshot(cpu: Double(value) / 10))
        }
        #expect(history.snapshots.count == 3)
        #expect(history.snapshots.map(\.cpu) == [0.3, 0.4, 0.5])
        #expect(history.latest?.cpu == 0.5)
    }

    @Test func capacityIsAtLeastOne() {
        var history = MetricsHistory(capacity: 0)
        history.append(MetricsSnapshot())
        history.append(MetricsSnapshot())
        #expect(history.snapshots.count == 1)
    }

    @Test func seriesSkipsMissingValues() {
        var history = MetricsHistory(capacity: 10)
        history.append(MetricsSnapshot(gpu: 0.2))
        history.append(MetricsSnapshot(gpu: nil))
        history.append(MetricsSnapshot(gpu: 0.8))
        #expect(history.series(\.gpu) == [0.2, 0.8])
        #expect(history.series { $0.tokensPerSecond }.isEmpty)
    }

    @Test func removeAllEmptiesHistory() {
        var history = MetricsHistory()
        history.append(MetricsSnapshot())
        history.removeAll()
        #expect(history.snapshots.isEmpty)
        #expect(history.latest == nil)
    }
}

@Suite("Compteurs du processeur")
struct CPUTicksTests {
    @Test func usageIsTheBusyShareOfTheDelta() {
        let before = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let after = CPUTicks(user: 150, system: 70, idle: 980, nice: 0)
        // 50 utilisateur + 20 système sur 200 ticks écoulés.
        #expect(abs(after.usage(since: before) - 0.35) < 0.0001)
    }

    @Test func noElapsedTicksMeansNoUsage() {
        let ticks = CPUTicks(user: 10, system: 20, idle: 30, nice: 40)
        #expect(ticks.usage(since: ticks) == 0)
    }

    @Test func countersGoingBackwardsAreIgnored() {
        let before = CPUTicks(user: 500, system: 500, idle: 500, nice: 0)
        let after = CPUTicks(user: 100, system: 100, idle: 600, nice: 0)
        #expect(after.usage(since: before) == 0)
    }

    @Test func usageStaysWithinZeroAndOne() {
        let before = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)
        let after = CPUTicks(user: 0, system: 10, idle: 0, nice: 0)
        #expect(after.usage(since: before) == 1)
    }
}

@Suite("Consommation par groupe de processus")
struct ResourceSamplerUsageTests {
    private let second: UInt64 = 1_000_000_000

    private func sample(
        pid: pid_t = 42,
        start: UInt64 = 1000,
        cpu: UInt64,
        energy: UInt64 = 0,
        memory: UInt64 = 0
    ) -> ProcessSample {
        ProcessSample(pid: pid, startTime: start, cpuTime: cpu, energy: energy, footprint: memory)
    }

    @Test func computesCPUAndPowerBetweenTwoMeasures() {
        let previous = sample(cpu: second, energy: second, memory: 100)
        let current = sample(cpu: 2 * second, energy: 2 * second, memory: 300)
        let usage = ResourceSampler.usage(
            of: [current],
            previous: [current.pid: previous],
            elapsed: second,
            processors: 2,
            countNewFromZero: false
        )
        // 1 s de processeur sur 1 s × 2 cœurs.
        #expect(abs(usage.cpu - 0.5) < 0.0001)
        // 1 J sur 1 s.
        #expect(usage.power.map { abs($0 - 1) < 0.0001 } == true)
        // La mémoire est celle d'aujourd'hui, pas un écart.
        #expect(usage.memory == 300)
        #expect(usage.processCount == 1)
    }

    @Test func firstMeasureCountsMemoryButNotCPU() {
        let current = sample(cpu: 5 * second, energy: 5 * second, memory: 1234)
        let usage = ResourceSampler.usage(
            of: [current],
            previous: [:],
            elapsed: 0,
            processors: 4,
            countNewFromZero: false
        )
        #expect(usage.cpu == 0)
        #expect(usage.power == nil)
        #expect(usage.memory == 1234)
    }

    @Test func processBornSinceLastMeasureCountsFromZero() {
        let current = sample(cpu: second, energy: second, memory: 10)
        let usage = ResourceSampler.usage(
            of: [current],
            previous: [:],
            elapsed: second,
            processors: 1,
            countNewFromZero: true
        )
        #expect(abs(usage.cpu - 1) < 0.0001)
        #expect(usage.power.map { abs($0 - 1) < 0.0001 } == true)
    }

    @Test func reusedPIDWithAnotherStartTimeIsANewProcess() {
        let old = sample(start: 1000, cpu: 10 * second, memory: 10)
        let current = sample(start: 2000, cpu: second, memory: 20)
        let usage = ResourceSampler.usage(
            of: [current],
            previous: [current.pid: old],
            elapsed: second,
            processors: 1,
            countNewFromZero: false
        )
        // L'ancien processus ne doit pas être confondu avec le nouveau.
        #expect(usage.cpu == 0)
        #expect(usage.memory == 20)
    }

    @Test func unknownEnergyLeavesPowerNil() {
        let current = sample(cpu: 2 * second)
        let usage = ResourceSampler.usage(
            of: [current],
            previous: [current.pid: sample(cpu: second)],
            elapsed: second,
            processors: 1,
            countNewFromZero: false
        )
        #expect(usage.power == nil)
    }

    @Test func usageIsClampedToOne() {
        let current = sample(cpu: 10 * second)
        let usage = ResourceSampler.usage(
            of: [current],
            previous: [current.pid: sample(cpu: 0)],
            elapsed: second,
            processors: 1,
            countNewFromZero: false
        )
        #expect(usage.cpu == 1)
    }

    @Test func sumsACodeGroup() {
        let one = sample(pid: 1, cpu: second, memory: 100)
        let two = sample(pid: 2, cpu: 2 * second, memory: 200)
        let usage = ResourceSampler.usage(
            of: [one, two],
            previous: [:],
            elapsed: 2 * second,
            processors: 2,
            countNewFromZero: true
        )
        // 3 s de processeur sur 2 s × 2 cœurs.
        #expect(abs(usage.cpu - 0.75) < 0.0001)
        #expect(usage.memory == 300)
        #expect(usage.processCount == 2)
    }
}

@Suite("Mesure réelle")
struct ResourceSamplerLiveTests {
    @Test func measuresTheCurrentProcess() {
        var sampler = ResourceSampler(tokenMeter: nil)
        let first = sampler.sample()
        #expect(first.memoryTotal > 0)
        #expect((0...1).contains(first.cpu))

        let second = sampler.sample()
        #expect(second.app.processCount == 1)
        #expect(second.app.memory > 0)
        #expect((0...1).contains(second.app.cpu))
        #expect(second.code.processCount >= 0)
    }

    @Test func tokenMeterFeedsTokensPerSecond() {
        let meter = TokenRateMeter(window: .seconds(10))
        let start = ContinuousClock.now
        meter.record(tokens: 10, at: start)
        meter.record(tokens: 25, at: start.advanced(by: .seconds(5)))
        let rate = meter.rate(at: start.advanced(by: .seconds(5)))
        #expect(rate.map { abs($0 - 5) < 0.0001 } == true)
    }
}

@Suite struct SamplingEngineTests {
    @Test func lowPowerDoublesTheInterval() {
        #expect(SamplingEngine.effectiveInterval(base: 2, lowPower: false) == 2)
        #expect(SamplingEngine.effectiveInterval(base: 2, lowPower: true) == 4)
        #expect(SamplingEngine.effectiveInterval(base: 0, lowPower: false) == 1)
    }

    @Test func samplesOffTheMainThread() async {
        let engine = SamplingEngine()
        let snapshot = await engine.sample()
        #expect(snapshot.memoryTotal > 0)
    }
}
