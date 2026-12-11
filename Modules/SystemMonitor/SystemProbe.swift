public import Darwin
import Foundation
import IOKit

/// Compteurs cumulés du processeur (en « ticks » du noyau), tous cœurs confondus.
public struct CPUTicks: Equatable, Sendable {
    public var user: UInt64
    public var system: UInt64
    public var idle: UInt64
    public var nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    /// Part du temps passé à travailler depuis `previous`, de 0 à 1.
    public func usage(since previous: CPUTicks) -> Double {
        // Soustraction protégée : un compteur qui recule (débordement 32 bits) donne 0.
        func delta(_ a: UInt64, _ b: UInt64) -> UInt64 { a >= b ? a - b : 0 }
        let busy = delta(user, previous.user) + delta(system, previous.system) + delta(nice, previous.nice)
        let total = busy + delta(idle, previous.idle)
        return total == 0 ? 0 : min(1, Double(busy) / Double(total))
    }
}

/// Relevé brut d'un processus : temps processeur et énergie cumulés depuis son lancement.
public struct ProcessSample: Equatable, Sendable {
    public var pid: pid_t
    /// Instant de lancement (distingue deux processus qui réutilisent le même numéro).
    public var startTime: UInt64
    /// Temps processeur cumulé, en nanosecondes.
    public var cpuTime: UInt64
    /// Énergie cumulée, en nanojoules (0 si le système ne la mesure pas).
    public var energy: UInt64
    /// Mémoire occupée, en octets.
    public var footprint: UInt64

    public init(pid: pid_t, startTime: UInt64, cpuTime: UInt64, energy: UInt64, footprint: UInt64) {
        self.pid = pid
        self.startTime = startTime
        self.cpuTime = cpuTime
        self.energy = energy
        self.footprint = footprint
    }
}

/// Lectures directes du système. Aucune ne demande de droits administrateur.
public enum SystemProbe {
    /// Compteurs du processeur, tous cœurs confondus.
    public static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return CPUTicks(
            user: UInt64(ticks.0),
            system: UInt64(ticks.1),
            idle: UInt64(ticks.2),
            nice: UInt64(ticks.3)
        )
    }

    /// Mémoire utilisée, calculée comme le Moniteur d'activité :
    /// mémoire des apps + mémoire résidente (wired) + mémoire compressée.
    public static func memoryUsed() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pageSize = UInt64(getpagesize())
        let anonymous = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let appPages = anonymous > purgeable ? anonymous - purgeable : 0
        let pages = appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return pages * pageSize
    }

    public static var memoryTotal: UInt64 { ProcessInfo.processInfo.physicalMemory }

    /// Pression mémoire (1 = normale, 2 = avertissement, 4 = critique).
    public static func memoryPressure() -> MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        switch level {
        case 4...: return .critical
        case 2...: return .warning
        default: return .normal
        }
    }

    /// Occupation de la carte graphique (0 à 1), lue dans le registre IOKit du pilote.
    public static func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
               let value = (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                // Plusieurs cartes (Mac Intel) : on garde la plus occupée.
                best = max(best ?? 0, min(1, max(0, value / 100)))
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return best
    }

    /// Le moteur neuronal est-il allumé ? macOS l'éteint dès qu'il ne sert plus.
    public static func neuralEngineActive() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("H11ANEIn"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let power = IORegistryEntryCreateCFProperty(service, "IOPowerManagement" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any],
            let state = (power["CurrentPowerState"] as? NSNumber)?.intValue
        else { return nil }
        return state > 0
    }

    public static func thermal() -> ThermalLevel { ThermalLevel(ProcessInfo.processInfo.thermalState) }

    /// Relevé d'un processus (temps processeur, énergie, mémoire), ou `nil` s'il n'existe plus.
    public static func sample(pid: pid_t) -> ProcessSample? {
        var info = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard result == 0 else { return nil }
        // Sur Apple Silicon, ces temps sont en unités d'horloge Mach, pas en nanosecondes.
        let cpu = machToNanoseconds(info.ri_user_time &+ info.ri_system_time)
        return ProcessSample(
            pid: pid,
            startTime: info.ri_proc_start_abstime,
            cpuTime: cpu,
            energy: info.ri_energy_nj,
            footprint: info.ri_phys_footprint
        )
    }

    /// Enfants directs d'un processus.
    public static func children(of pid: pid_t) -> [pid_t] {
        var capacity = 64
        while true {
            var buffer = [pid_t](repeating: 0, count: capacity)
            let bytes = buffer.withUnsafeMutableBytes {
                proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), $0.baseAddress, Int32($0.count))
            }
            guard bytes > 0 else { return [] }
            let count = Int(bytes) / MemoryLayout<pid_t>.size
            if count < capacity || capacity >= 8192 {
                return buffer.prefix(count).filter { $0 > 0 }
            }
            capacity *= 4
        }
    }

    /// Tous les descendants d'un processus (enfants, petits-enfants…), sans lui-même.
    public static func descendants(of root: pid_t) -> [pid_t] {
        var result: [pid_t] = []
        var seen: Set<pid_t> = [root]
        var queue = [root]
        while let pid = queue.popLast() {
            for child in children(of: pid) where seen.insert(child).inserted {
                result.append(child)
                queue.append(child)
            }
            if result.count > 4096 { break }
        }
        return result
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func machToNanoseconds(_ value: UInt64) -> UInt64 {
        let info = timebase
        guard info.denom != 0, info.numer != info.denom else { return value }
        return UInt64(Double(value) * Double(info.numer) / Double(info.denom))
    }
}
