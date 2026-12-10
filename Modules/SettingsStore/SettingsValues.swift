import Core

/// Langue de l'interface. `system` suit la langue de macOS.
public enum InterfaceLanguage: String, Codable, CaseIterable, Sendable {
    case system
    case french = "fr"
    case english = "en"
}

/// Toutes les valeurs de réglage, sous forme d'un struct simple et `Codable`.
///
/// Le décodage est **tolérant** : une clé absente, inconnue ou mal typée prend
/// sa valeur par défaut au lieu de faire échouer le chargement. Ajouter un réglage
/// dans une future version ne casse donc jamais les réglages existants.
public struct SettingsValues: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion = SettingsValues.currentSchemaVersion

    // Général
    public var interfaceLanguage = InterfaceLanguage.system
    public var hasCompletedOnboarding = false

    // Apparence
    public var glassEnabled = true

    // Exécution
    public var liveModeEnabled = true
    public var liveDebounceMilliseconds = 300

    /// Mode sûr en Live : écriture de fichiers, réseau et sous-processus bloqués.
    public var safeModeEnabled = true
    /// Temps maximal d'une exécution automatique, en secondes.
    public var liveTimeoutSeconds = 5
    /// Aperçu en direct activé (panneau central).
    public var livePreviewEnabled = true
    /// `false` = aperçu manuel : mis à jour seulement avec ⌘R.
    public var previewUpdatesLive = true

    // Éditeur
    public var editorSoftWrap = true
    public var editorFontSize: Double = 13

    public init() {}

    /// Copie dont toutes les valeurs numériques sont ramenées dans leurs bornes.
    public func normalized() -> SettingsValues {
        var copy = self
        copy.schemaVersion = Self.currentSchemaVersion
        copy.liveDebounceMilliseconds = liveDebounceMilliseconds.clamped(to: LayoutLimits.liveDebounceMilliseconds)
        copy.liveTimeoutSeconds = liveTimeoutSeconds.clamped(to: LayoutLimits.liveTimeoutSeconds)
        copy.editorFontSize = editorFontSize.clamped(to: 9...32)
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, interfaceLanguage, hasCompletedOnboarding, glassEnabled
        case liveModeEnabled, liveDebounceMilliseconds
        case safeModeEnabled, liveTimeoutSeconds, livePreviewEnabled, previewUpdatesLive
        case editorSoftWrap, editorFontSize
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SettingsValues()

        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            // `try?` absorbe les erreurs de type ; `?? nil` aplatit l'optionnel double.
            ((try? container.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }

        schemaVersion = value(.schemaVersion, defaults.schemaVersion)
        interfaceLanguage = value(.interfaceLanguage, defaults.interfaceLanguage)
        hasCompletedOnboarding = value(.hasCompletedOnboarding, defaults.hasCompletedOnboarding)
        glassEnabled = value(.glassEnabled, defaults.glassEnabled)
        liveModeEnabled = value(.liveModeEnabled, defaults.liveModeEnabled)
        liveDebounceMilliseconds = value(.liveDebounceMilliseconds, defaults.liveDebounceMilliseconds)
        safeModeEnabled = value(.safeModeEnabled, defaults.safeModeEnabled)
        liveTimeoutSeconds = value(.liveTimeoutSeconds, defaults.liveTimeoutSeconds)
        livePreviewEnabled = value(.livePreviewEnabled, defaults.livePreviewEnabled)
        previewUpdatesLive = value(.previewUpdatesLive, defaults.previewUpdatesLive)
        editorSoftWrap = value(.editorSoftWrap, defaults.editorSoftWrap)
        editorFontSize = value(.editorFontSize, defaults.editorFontSize)
    }
}
