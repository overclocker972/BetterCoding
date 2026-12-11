// Décision du mode économie, séparée de la surveillance système pour être testable.

/// Pourquoi les fonds animés sont en pause.
public enum EnergyPauseReason: String, Sendable, CaseIterable {
    /// Réglage « Toujours en pause ».
    case alwaysPaused
    /// Mode Économie d'énergie de macOS.
    case lowPowerMode
    /// Le Mac chauffe (état thermique élevé ou critique).
    case thermalPressure
    /// Le Mac est sur batterie.
    case batteryPower
}

/// État énergétique du Mac à un instant donné.
public struct EnergyConditions: Equatable, Sendable {
    public var onBattery: Bool
    public var lowPowerMode: Bool
    public var thermalPressure: Bool

    public init(onBattery: Bool = false, lowPowerMode: Bool = false, thermalPressure: Bool = false) {
        self.onBattery = onBattery
        self.lowPowerMode = lowPowerMode
        self.thermalPressure = thermalPressure
    }
}

public enum EnergyPolicy {
    /// Raison de mettre les fonds animés en pause, ou `nil` s'ils peuvent tourner.
    /// La fenêtre inactive et « Réduire les animations » sont gérés à part,
    /// par la vue : ils mettent en pause quel que soit le mode.
    public static func pauseReason(mode: EnergySaverMode, conditions: EnergyConditions) -> EnergyPauseReason? {
        switch mode {
        case .always:
            return .alwaysPaused
        case .never:
            return nil
        case .automatic:
            if conditions.lowPowerMode { return .lowPowerMode }
            if conditions.thermalPressure { return .thermalPressure }
            if conditions.onBattery { return .batteryPower }
            return nil
        }
    }
}
