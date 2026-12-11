import Foundation
import Observation
import Core

/// Arborescence visible du projet : dossiers dépliés et contenu lu à la demande.
///
/// Le contenu d'un dossier n'est lu que lorsqu'il est déplié, puis gardé en cache
/// jusqu'à `reload()` (création, renommage, bouton « Actualiser »).
@MainActor
@Observable
final class ProjectTree {
    struct Row: Identifiable, Hashable {
        let item: ProjectItem
        let depth: Int
        var id: URL { item.url }
    }

    private(set) var expanded: Set<URL> = []
    @ObservationIgnored private var cache: [URL: [ProjectItem]] = [:]
    /// Incrémenté pour que la liste se redessine après un `reload()`.
    private(set) var revision = 0

    func isExpanded(_ url: URL) -> Bool { expanded.contains(url) }

    func toggle(_ url: URL) {
        if expanded.contains(url) { expanded.remove(url) } else { expanded.insert(url) }
    }

    func expand(_ url: URL) { expanded.insert(url) }

    /// Nouveau projet : tout est replié.
    func reset() {
        expanded.removeAll()
        reload()
    }

    /// Oublie le contenu lu : il sera relu au prochain affichage.
    func reload() {
        cache.removeAll()
        // Les dossiers dépliés qui n'existent plus sont oubliés.
        expanded = expanded.filter { FileManager.default.fileExists(atPath: $0.path) }
        revision += 1
    }

    /// Lignes visibles, dans l'ordre d'affichage.
    func rows(root: URL) -> [Row] {
        _ = revision
        var rows: [Row] = []
        append(children(of: root), depth: 0, to: &rows)
        return rows
    }

    private func append(_ items: [ProjectItem], depth: Int, to rows: inout [Row]) {
        for item in items {
            rows.append(Row(item: item, depth: depth))
            if item.isDirectory, expanded.contains(item.url) {
                append(children(of: item.url), depth: depth + 1, to: &rows)
            }
        }
    }

    private func children(of url: URL) -> [ProjectItem] {
        if let cached = cache[url] { return cached }
        let items = ProjectFiles.children(of: url)
        cache[url] = items
        return items
    }
}
