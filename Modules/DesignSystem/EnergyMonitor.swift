import Foundation
public import Observation
public import Core
import IOKit.ps

/// Surveille l'état énergétique du Mac : batterie, mode Économie d'énergie, chaleur.
///
/// Tout passe par des notifications du système (aucune scrutation) : l'objet
/// ne consomme rien tant que rien ne change.
@MainActor
@Observable
public final class EnergyMonitor {
    public static let shared = EnergyMonitor()

    public private(set) var conditions = EnergyConditions()

    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var powerSource: CFRunLoopSource?

    private init() {
        refresh()

        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            ProcessInfo.thermalStateDidChangeNotification,
            .NSProcessInfoPowerStateDidChange,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }

        // Branchement / débranchement du secteur.
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<EnergyMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSource = source
        }
    }

    /// Raison de mettre les fonds en pause pour ce mode, ou `nil`.
    public func pauseReason(for mode: EnergySaverMode) -> EnergyPauseReason? {
        EnergyPolicy.pauseReason(mode: mode, conditions: conditions)
    }

    private func refresh() {
        let processInfo = ProcessInfo.processInfo
        let thermal = processInfo.thermalState
        let updated = EnergyConditions(
            onBattery: Self.isOnBattery(),
            lowPowerMode: processInfo.isLowPowerModeEnabled,
            thermalPressure: thermal == .serious || thermal == .critical
        )
        if updated != conditions { conditions = updated }
    }

    private static func isOnBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return false }
        return (type as String) == kIOPSBatteryPowerValue
    }
}
