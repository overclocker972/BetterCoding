public import Core

/// Langue de l'interface. `system` suit la langue de macOS.
public enum InterfaceLanguage: String, Codable, CaseIterable, Sendable {
    case system
    case french = "fr"
    case english = "en"
}

/// Langage avec lequel l'utilisateur veut surtout travailler (choisi à l'accueil).
public enum StarterLanguage: String, Codable, CaseIterable, Sendable {
    case python
    /// HTML / CSS / JavaScript.
    case web
}

/// Niveau déclaré à l'accueil ; sert à adapter les explications de l'IA.
public enum ExperienceLevel: String, Codable, CaseIterable, Sendable {
    case beginner, intermediate, advanced
}

/// Créativité des réponses de l'IA (température).
public enum AICreativity: String, Codable, CaseIterable, Sendable {
    /// Chaque tâche choisit (précis pour le code, plus libre pour discuter).
    case automatic
    case precise, balanced, creative

    /// Température envoyée au modèle ; `nil` = automatique.
    public var temperature: Double? {
        switch self {
        case .automatic: nil
        case .precise: 0.1
        case .balanced: 0.5
        case .creative: 0.9
        }
    }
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
    /// Langage préféré, choisi à l'accueil (ouvre le bon brouillon au démarrage).
    public var preferredLanguage = StarterLanguage.python
    /// Niveau de l'utilisateur, choisi à l'accueil.
    public var experienceLevel = ExperienceLevel.beginner

    // Apparence
    public var glassEnabled = true
    /// Nature du fond : dégradé intégré, image ou vidéo.
    public var wallpaperKind = WallpaperKind.gradient
    /// Dégradé utilisé quand `wallpaperKind == .gradient`.
    public var gradientPreset = GradientPreset.nebula
    /// Chemin de l'image de fond (vide = aucune).
    public var wallpaperImagePath = ""
    /// Chemin de la vidéo de fond (vide = aucune).
    public var wallpaperVideoPath = ""
    /// Derniers fichiers utilisés comme fond (images et vidéos), du plus récent au plus ancien.
    public var recentWallpapers: [String] = []
    /// Teinte du voile posé sur le fond.
    public var veilTint = VeilTint.automatic
    /// Opacité du voile (0 = invisible).
    public var veilOpacity = 0.22
    /// Flou du fond image/vidéo, en points.
    public var wallpaperBlur: Double = 0
    /// Quand mettre les fonds animés en pause pour économiser l'énergie.
    public var energySaver = EnergySaverMode.automatic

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
    public var editorShowMinimap = true
    /// Valeurs Python affichées en gris au bout des lignes (`x = 42`, `×5`).
    public var editorShowInlineValues = true
    /// Serveur de langage (LSP) : erreurs soulignées, aller à la définition.
    public var editorLanguageServer = true
    /// Accolades colorées selon leur niveau d'imbrication.
    public var editorBracketColors = true
    /// Bulle d'aide (type, documentation) au survol d'un symbole, donnée par le serveur de langage.
    public var editorSymbolHover = true
    /// ruff : problèmes de style et imports inutiles soulignés dans les fichiers Python.
    public var editorRuff = true
    public var editorFontSize: Double = 13
    /// Historique local : copies datées de chaque fichier, pour revenir en arrière.
    public var historyEnabled = true
    /// Nombre de versions gardées par fichier.
    public var historyMaxEntries = 50

    // IA (Apple Intelligence, modèles locaux ou serveur choisi par l'utilisateur)
    /// Interrupteur général : `false` masque le panneau IA et toutes les actions IA.
    public var aiEnabled = true
    /// Menu « IA » au clic droit dans l'éditeur.
    public var aiEditorMenuEnabled = true
    /// Boutons « Corriger avec l'IA » / « Comprendre l'erreur » sur les erreurs.
    public var aiErrorHelpEnabled = true
    /// Suggestions en gris pendant la frappe (Tab pour accepter).
    public var aiInlineCompletionEnabled = true
    /// Ouvrir le panneau IA quand une demande est lancée depuis l'éditeur ou une erreur.
    public var aiAutoOpenPanel = true
    /// L'IA peut lire les autres fichiers du projet ouvert (jamais en dehors).
    public var aiReadsProjectFiles = true
    /// L'IA écrit son code directement dans l'éditeur (sinon : une proposition à appliquer).
    public var aiWritesDirectly = true
    /// Moteur d'IA choisi : `apple-intelligence`, `llama:<fichier>.gguf`, `mlx:<dossier>`
    /// ou `server:<id>` (identifiant du fournisseur).
    public var aiProviderID = "apple-intelligence"
    /// Serveurs d'IA ajoutés par l'utilisateur (Ollama, LM Studio, API…). Les clés sont dans le Trousseau.
    public var aiServers: [AIServer] = []
    /// Moteur par usage (`completion`, `debugging`, `lessons`) ; absent = le moteur principal.
    public var aiUseProviderIDs: [String: String] = [:]
    /// Créativité des réponses.
    public var aiCreativity = AICreativity.automatic
    /// Fenêtre de contexte des modèles locaux, en jetons ; 0 = automatique.
    public var aiContextSize = 0
    /// Consigne ajoutée à chaque demande (ex. « Utilise des noms de variables en anglais »).
    public var aiCustomInstructions = ""

    // Raccourcis clavier
    /// Raccourcis changés par l'utilisateur, par action (`ShortcutAction`) ;
    /// une touche vide retire le raccourci. Les actions absentes gardent celui d'origine.
    public var customShortcuts: [String: KeyCombo] = [:]

    /// Chaque fonction IA n'est active que si l'interrupteur général l'est aussi.
    public var aiEditorMenuActive: Bool { aiEnabled && aiEditorMenuEnabled }
    public var aiErrorHelpActive: Bool { aiEnabled && aiErrorHelpEnabled }
    public var aiInlineCompletionActive: Bool { aiEnabled && aiInlineCompletionEnabled }
    public var aiAutoOpenPanelActive: Bool { aiEnabled && aiAutoOpenPanel }

    // Moniteur de ressources
    /// Mesures du processeur, de la mémoire et de l'énergie activées.
    public var monitorEnabled = true
    /// Intervalle entre deux mesures, en secondes.
    public var monitorIntervalSeconds = 1
    /// Afficher les indicateurs CPU/RAM dans la barre d'outils.
    public var monitorShowInToolbar = true

    // Mini-lecteur de musique
    /// Suivre le morceau en cours dans Musique ou Spotify.
    public var musicEnabled = true
    /// Lecteur suivi : "auto", "appleMusic" ou "spotify".
    public var musicSource = "auto"
    /// Afficher le mini-lecteur dans la barre d'outils.
    public var musicShowInToolbar = true
    /// Afficher la pochette de l'album.
    public var musicShowArtwork = true

    public init() {}

    /// Copie dont toutes les valeurs numériques sont ramenées dans leurs bornes.
    public func normalized() -> SettingsValues {
        var copy = self
        copy.schemaVersion = Self.currentSchemaVersion
        copy.liveDebounceMilliseconds = liveDebounceMilliseconds.clamped(to: LayoutLimits.liveDebounceMilliseconds)
        copy.liveTimeoutSeconds = liveTimeoutSeconds.clamped(to: LayoutLimits.liveTimeoutSeconds)
        copy.editorFontSize = editorFontSize.clamped(to: 9...32)
        copy.historyMaxEntries = historyMaxEntries.clamped(to: 5...200)
        copy.monitorIntervalSeconds = monitorIntervalSeconds.clamped(to: LayoutLimits.monitorIntervalSeconds)
        copy.veilOpacity = veilOpacity.clamped(to: AppearanceLimits.veilOpacity)
        copy.wallpaperBlur = wallpaperBlur.clamped(to: AppearanceLimits.wallpaperBlur)
        copy.recentWallpapers = Array(recentWallpapers.filter { !$0.isEmpty }.prefix(AppearanceLimits.recentWallpapers))
        copy.customShortcuts = customShortcuts.filter { ShortcutAction(rawValue: $0.key) != nil }
        return copy
    }

    /// Utilise un fichier image ou vidéo comme fond, et le place en tête des récents
    /// (sans doublon, liste limitée à `AppearanceLimits.recentWallpapers`).
    public mutating func useWallpaperFile(_ path: String, kind: WallpaperKind) {
        guard !path.isEmpty else { return }
        switch kind {
        case .image: wallpaperImagePath = path
        case .video: wallpaperVideoPath = path
        case .gradient: return
        }
        wallpaperKind = kind
        recentWallpapers.removeAll { $0 == path }
        recentWallpapers.insert(path, at: 0)
        recentWallpapers = Array(recentWallpapers.prefix(AppearanceLimits.recentWallpapers))
    }

    /// Retire un fichier des récents ; si c'était le fond actuel, revient au dégradé.
    public mutating func forgetWallpaperFile(_ path: String) {
        recentWallpapers.removeAll { $0 == path }
        if (wallpaperKind == .image && wallpaperImagePath == path)
            || (wallpaperKind == .video && wallpaperVideoPath == path) {
            wallpaperKind = .gradient
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, interfaceLanguage, hasCompletedOnboarding, preferredLanguage, experienceLevel
        case glassEnabled
        case wallpaperKind, gradientPreset, wallpaperImagePath, wallpaperVideoPath, recentWallpapers
        case veilTint, veilOpacity, wallpaperBlur, energySaver
        case liveModeEnabled, liveDebounceMilliseconds
        case safeModeEnabled, liveTimeoutSeconds, livePreviewEnabled, previewUpdatesLive
        case editorSoftWrap, editorShowMinimap, editorShowInlineValues, editorLanguageServer, editorFontSize
        case editorBracketColors, editorSymbolHover, editorRuff
        case historyEnabled, historyMaxEntries
        case monitorEnabled, monitorIntervalSeconds, monitorShowInToolbar
        case musicEnabled, musicSource, musicShowInToolbar, musicShowArtwork
        case aiEnabled, aiEditorMenuEnabled, aiErrorHelpEnabled, aiInlineCompletionEnabled
        case aiAutoOpenPanel, aiReadsProjectFiles, aiWritesDirectly, aiProviderID
        case aiUseProviderIDs, aiCreativity, aiContextSize, aiCustomInstructions, aiServers
        case customShortcuts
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
        preferredLanguage = value(.preferredLanguage, defaults.preferredLanguage)
        experienceLevel = value(.experienceLevel, defaults.experienceLevel)
        glassEnabled = value(.glassEnabled, defaults.glassEnabled)
        wallpaperKind = value(.wallpaperKind, defaults.wallpaperKind)
        gradientPreset = value(.gradientPreset, defaults.gradientPreset)
        wallpaperImagePath = value(.wallpaperImagePath, defaults.wallpaperImagePath)
        wallpaperVideoPath = value(.wallpaperVideoPath, defaults.wallpaperVideoPath)
        recentWallpapers = value(.recentWallpapers, defaults.recentWallpapers)
        veilTint = value(.veilTint, defaults.veilTint)
        veilOpacity = value(.veilOpacity, defaults.veilOpacity)
        wallpaperBlur = value(.wallpaperBlur, defaults.wallpaperBlur)
        energySaver = value(.energySaver, defaults.energySaver)
        liveModeEnabled = value(.liveModeEnabled, defaults.liveModeEnabled)
        liveDebounceMilliseconds = value(.liveDebounceMilliseconds, defaults.liveDebounceMilliseconds)
        safeModeEnabled = value(.safeModeEnabled, defaults.safeModeEnabled)
        liveTimeoutSeconds = value(.liveTimeoutSeconds, defaults.liveTimeoutSeconds)
        livePreviewEnabled = value(.livePreviewEnabled, defaults.livePreviewEnabled)
        previewUpdatesLive = value(.previewUpdatesLive, defaults.previewUpdatesLive)
        editorSoftWrap = value(.editorSoftWrap, defaults.editorSoftWrap)
        editorShowMinimap = value(.editorShowMinimap, defaults.editorShowMinimap)
        editorShowInlineValues = value(.editorShowInlineValues, defaults.editorShowInlineValues)
        editorLanguageServer = value(.editorLanguageServer, defaults.editorLanguageServer)
        editorFontSize = value(.editorFontSize, defaults.editorFontSize)
        editorBracketColors = value(.editorBracketColors, defaults.editorBracketColors)
        editorSymbolHover = value(.editorSymbolHover, defaults.editorSymbolHover)
        editorRuff = value(.editorRuff, defaults.editorRuff)
        historyEnabled = value(.historyEnabled, defaults.historyEnabled)
        historyMaxEntries = value(.historyMaxEntries, defaults.historyMaxEntries)
        monitorEnabled = value(.monitorEnabled, defaults.monitorEnabled)
        monitorIntervalSeconds = value(.monitorIntervalSeconds, defaults.monitorIntervalSeconds)
        monitorShowInToolbar = value(.monitorShowInToolbar, defaults.monitorShowInToolbar)
        musicEnabled = value(.musicEnabled, defaults.musicEnabled)
        musicSource = value(.musicSource, defaults.musicSource)
        musicShowInToolbar = value(.musicShowInToolbar, defaults.musicShowInToolbar)
        musicShowArtwork = value(.musicShowArtwork, defaults.musicShowArtwork)
        aiEnabled = value(.aiEnabled, defaults.aiEnabled)
        aiEditorMenuEnabled = value(.aiEditorMenuEnabled, defaults.aiEditorMenuEnabled)
        aiErrorHelpEnabled = value(.aiErrorHelpEnabled, defaults.aiErrorHelpEnabled)
        aiInlineCompletionEnabled = value(.aiInlineCompletionEnabled, defaults.aiInlineCompletionEnabled)
        aiAutoOpenPanel = value(.aiAutoOpenPanel, defaults.aiAutoOpenPanel)
        aiReadsProjectFiles = value(.aiReadsProjectFiles, defaults.aiReadsProjectFiles)
        aiWritesDirectly = value(.aiWritesDirectly, defaults.aiWritesDirectly)
        aiProviderID = value(.aiProviderID, defaults.aiProviderID)
        aiUseProviderIDs = value(.aiUseProviderIDs, defaults.aiUseProviderIDs)
        aiServers = value(.aiServers, defaults.aiServers)
        aiCreativity = value(.aiCreativity, defaults.aiCreativity)
        aiContextSize = value(.aiContextSize, defaults.aiContextSize)
        aiCustomInstructions = value(.aiCustomInstructions, defaults.aiCustomInstructions)
        customShortcuts = value(.customShortcuts, defaults.customShortcuts)
    }
}
