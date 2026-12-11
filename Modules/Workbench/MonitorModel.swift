import AppKit
import Foundation
import Observation
import SettingsStore
import SystemMonitor

/// Alimente le moniteur en arrière-plan : une mesure par intervalle réglable.
///
/// La mesure s'arrête quand le moniteur est désactivé ou que l'app passe en
/// arrière-plan ; elle reprend d'elle-même au retour.
@MainActor
@Observable
final class MonitorModel {
    /// Dernière mesure, `nil` tant que la première n'est pas arrivée.
    private(set) var latest: MetricsSnapshot?
    /// Les dernières mesures, pour tracer les courbes (2 min à 1 s).
    private(set) var history = MetricsHistory(capacity: 120)
    /// `true` quand aucune mesure n'est prise pour l'instant.
    private(set) var isPaused = true

    @ObservationIgnored private let engine = SamplingEngine()
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var task: Task<Void, Never>?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                let interval = SamplingEngine.effectiveInterval(
                    base: self.settings.values.monitorIntervalSeconds,
                    lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
                )
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// Prend une mesure si les conditions le permettent.
    private func tick() async {
        let enabled = settings.values.monitorEnabled
        // En arrière-plan, inutile de consommer : on reprend au retour.
        isPaused = !enabled || !NSApplication.shared.isActive
        guard !isPaused else { return }
        // La mesure elle-même tourne dans l'acteur, hors du fil principal.
        let snapshot = await engine.sample()
        latest = snapshot
        history.append(snapshot)
    }
}
