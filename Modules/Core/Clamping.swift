// Petits utilitaires numériques partagés par tous les modules.

public extension Comparable {
    /// Renvoie la valeur ramenée dans l'intervalle donné.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
