// Bornes de mise en page et de réglages, centralisées pour que l'UI,
// la persistance et les tests utilisent exactement les mêmes valeurs.

public enum LayoutLimits {
    /// Largeur de la barre latérale (points).
    public static let sidebarWidth: ClosedRange<Double> = 160...420
    /// Largeur du panneau IA (points).
    public static let aiPanelWidth: ClosedRange<Double> = 280...620
    /// Hauteur du panneau du bas (points).
    public static let bottomPanelHeight: ClosedRange<Double> = 110...600
    /// Part de la zone centrale occupée par le code.
    public static let codeFraction: ClosedRange<Double> = 0.2...0.8
    /// Délai du mode Live après la dernière frappe (millisecondes).
    public static let liveDebounceMilliseconds: ClosedRange<Int> = 50...2000
    /// Temps maximal d'une exécution en mode Live (secondes).
    public static let liveTimeoutSeconds: ClosedRange<Int> = 1...60
    /// Intervalle entre deux mesures du moniteur de ressources (secondes).
    public static let monitorIntervalSeconds: ClosedRange<Int> = 1...10

    /// En dessous de cette largeur de fenêtre, le panneau IA passe en superposition.
    public static let aiInlineMinimumWindowWidth: Double = 1500
    /// En dessous de cette largeur de fenêtre, code et aperçu passent en onglets.
    public static let splitMinimumWindowWidth: Double = 1080
}
