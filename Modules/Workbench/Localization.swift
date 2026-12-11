import SwiftUI

// Raccourcis de localisation : toutes les chaînes de ce module vivent dans
// Resources/{fr,en}.lproj/Localizable.strings (français = langue de référence).

extension Text {
    /// Texte localisé depuis le bundle du module Workbench.
    init(l key: LocalizedStringKey) {
        self.init(key, bundle: .module)
    }
}

/// Chaîne localisée pour les API qui attendent un `String` (aides, libellés…).
func L(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

/// Chaîne localisée dont la clé est calculée à l'exécution (clé venant d'un autre module…).
func L(dynamic key: String) -> String {
    Bundle.module.localizedString(forKey: key, value: nil, table: nil)
}
