public import Foundation
public import Observation
import Core

/// Mémorise une `WorkspaceLayout` par projet (clé = identifiant du projet,
/// par exemple son chemin). Tant qu'aucun projet n'est ouvert, la clé `scratch`
/// est utilisée.
@MainActor
@Observable
public final class LayoutStore {
    public static let storageKey = "BetterCoding.layouts.v1"
    public static let scratchProjectID = "scratch"

    public private(set) var projectID: String

    public var layout: WorkspaceLayout {
        didSet {
            guard layout != oldValue else { return }
            layouts[projectID] = layout
            persist()
        }
    }

    @ObservationIgnored private var layouts: [String: WorkspaceLayout]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = LayoutStore.storageKey,
        projectID: String = LayoutStore.scratchProjectID
    ) {
        self.defaults = defaults
        self.key = key
        self.projectID = projectID
        var stored: [String: WorkspaceLayout] = [:]
        if let data = defaults.data(forKey: key) {
            do {
                stored = try JSONDecoder().decode([String: WorkspaceLayout].self, from: data)
            } catch {
                Log.settings.error("Dispositions illisibles, valeurs par défaut : \(error.localizedDescription)")
            }
        }
        layouts = stored
        layout = (stored[projectID] ?? WorkspaceLayout()).normalized()
    }

    /// Bascule vers la disposition mémorisée d'un autre projet (ou la disposition par défaut).
    public func switchProject(to id: String) {
        guard id != projectID else { return }
        projectID = id
        layout = (layouts[id] ?? WorkspaceLayout()).normalized()
    }

    /// Applique un préréglage au projet courant.
    public func apply(_ preset: LayoutPreset) {
        layout = layout.applying(preset)
    }

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(layouts), forKey: key)
        } catch {
            Log.settings.error("Échec de l'enregistrement de la disposition : \(error.localizedDescription)")
        }
    }
}
