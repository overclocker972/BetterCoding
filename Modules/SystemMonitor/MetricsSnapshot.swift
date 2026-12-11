public import Foundation

/// Consommation d'un groupe de processus (l'app elle-même, ou le code lancé).
public struct ProcessUsage: Equatable, Sendable {
    /// Part du processeur du Mac entier, de 0 à 1 (1 = tous les cœurs à fond).
    public var cpu: Double
    /// Mémoire réellement occupée (« empreinte », comme le Moniteur d'activité), en octets.
    public var memory: UInt64
    /// Puissance électrique estimée par le système, en watts (`nil` si inconnue).
    public var power: Double?
    /// Nombre de processus comptés.
    public var processCount: Int

    public init(cpu: Double = 0, memory: UInt64 = 0, power: Double? = nil, processCount: Int = 0) {
        self.cpu = cpu
        self.memory = memory
        self.power = power
        self.processCount = processCount
    }
}

/// État thermique du Mac, tel que macOS le donne.
public enum ThermalLevel: Int, Comparable, Sendable, CaseIterable {
    case nominal, fair, serious, critical

    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .serious
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Pression mémoire signalée par le système.
public enum MemoryPressure: Int, Comparable, Sendable {
    case normal, warning, critical

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Une mesure complète, prise à un instant donné.
public struct MetricsSnapshot: Equatable, Sendable {
    public var date: Date
    /// Processeur du Mac entier, de 0 à 1.
    public var cpu: Double
    /// Occupation de la carte graphique, de 0 à 1 (`nil` si inconnue).
    public var gpu: Double?
    /// Moteur neuronal (ANE) allumé ? `nil` si le Mac n'en a pas ou si l'état est illisible.
    /// macOS ne donne pas son taux d'occupation sans droits administrateur.
    public var neuralEngineActive: Bool?
    public var memoryUsed: UInt64
    public var memoryTotal: UInt64
    public var memoryPressure: MemoryPressure
    public var thermal: ThermalLevel
    /// BetterCoding lui-même (interface, éditeur, IA intégrée).
    public var app: ProcessUsage
    /// Tout ce que l'app a lancé : Python, terminal et leurs enfants.
    public var code: ProcessUsage
    /// Débit de l'IA en jetons par seconde, `nil` si aucune génération récente.
    public var tokensPerSecond: Double?

    public init(
        date: Date = Date(),
        cpu: Double = 0,
        gpu: Double? = nil,
        neuralEngineActive: Bool? = nil,
        memoryUsed: UInt64 = 0,
        memoryTotal: UInt64 = 0,
        memoryPressure: MemoryPressure = .normal,
        thermal: ThermalLevel = .nominal,
        app: ProcessUsage = ProcessUsage(),
        code: ProcessUsage = ProcessUsage(),
        tokensPerSecond: Double? = nil
    ) {
        self.date = date
        self.cpu = cpu
        self.gpu = gpu
        self.neuralEngineActive = neuralEngineActive
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.memoryPressure = memoryPressure
        self.thermal = thermal
        self.app = app
        self.code = code
        self.tokensPerSecond = tokensPerSecond
    }

    /// Part de la mémoire utilisée, de 0 à 1.
    public var memoryFraction: Double {
        memoryTotal == 0 ? 0 : min(1, Double(memoryUsed) / Double(memoryTotal))
    }
}
