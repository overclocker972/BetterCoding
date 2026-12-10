public import Foundation
public import Observation
import Core

/// Source de vérité observable des réglages, partagée par toute l'app.
///
/// Toute modification de `values` est enregistrée immédiatement dans `UserDefaults`
/// (encodée en JSON sous une seule clé versionnée). Les tests injectent une suite
/// `UserDefaults` dédiée pour ne jamais toucher aux réglages réels.
@MainActor
@Observable
public final class AppSettings {
    public static let storageKey = "BetterCoding.settings.v1"

    public var values: SettingsValues {
        didSet {
            guard values != oldValue else { return }
            persist()
            if values.interfaceLanguage != oldValue.interfaceLanguage {
                values.interfaceLanguage.applyAsAppleLanguages(in: defaults)
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String

    public init(defaults: UserDefaults = .standard, key: String = AppSettings.storageKey) {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key) {
            do {
                values = try JSONDecoder().decode(SettingsValues.self, from: data).normalized()
            } catch {
                Log.settings.error("Réglages illisibles, valeurs par défaut utilisées : \(error.localizedDescription)")
                values = SettingsValues()
            }
        } else {
            values = SettingsValues()
        }
    }

    /// Remet tous les réglages à leurs valeurs par défaut.
    public func resetToDefaults() {
        values = SettingsValues()
    }

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(values), forKey: key)
        } catch {
            Log.settings.error("Échec de l'enregistrement des réglages : \(error.localizedDescription)")
        }
    }
}

public extension InterfaceLanguage {
    /// Applique la langue au prochain lancement via la clé standard `AppleLanguages`
    /// du domaine de l'app. `system` supprime la surcharge.
    func applyAsAppleLanguages(in defaults: UserDefaults) {
        switch self {
        case .system: defaults.removeObject(forKey: "AppleLanguages")
        case .french, .english: defaults.set([rawValue], forKey: "AppleLanguages")
        }
    }
}
