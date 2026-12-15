import Foundation
import Testing
@testable import Workbench

/// Restauration de session : curseur, sélection et défilement gardés pour chaque fichier.
@MainActor
@Suite("Session — curseur et défilement par fichier")
struct SessionRestoreTests {
    let directory: URL
    let defaults: UserDefaults
    let suiteName = "SessionRestoreTests-\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appending(path: "SessionRestoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suiteName))
        // Aucun brouillon d'exemple : la session part sans onglet.
        defaults.set([String](), forKey: "BetterCoding.openFiles")
    }

    private func cleanUp() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeWorkspace() -> WorkspaceSession {
        WorkspaceSession(scratchDirectory: directory.appending(path: "Scratch"), defaults: defaults)
    }

    private func makeFile(_ name: String, lines: Int = 50) throws -> URL {
        let url = directory.appending(path: name)
        let text = (1...lines).map { "ligne \($0)" }.joined(separator: "\n")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.standardizedFileURL
    }

    private func id(of url: URL, in workspace: WorkspaceSession) throws -> UUID {
        try #require(workspace.documents.first { $0.url == url }).id
    }

    @Test func positionSurvivesRelaunch() throws {
        defer { cleanUp() }
        let a = try makeFile("a.py")
        let b = try makeFile("b.py")
        let workspace = makeWorkspace()
        #expect(workspace.open(a))
        #expect(workspace.open(b))
        let state = EditorViewState(selectionLocation: 120, selectionLength: 5, line: 17, scrollY: 340)
        workspace.rememberViewState(state, for: try id(of: a, in: workspace))
        workspace.saveAll()

        let relaunched = makeWorkspace()
        #expect(relaunched.selected?.url == b)
        #expect(relaunched.cursorLine == 1)
        let restored = relaunched.viewState(for: try id(of: a, in: relaunched))
        #expect(restored == state)
        #expect(relaunched.viewState(for: try id(of: b, in: relaunched)) == nil)
    }

    @Test func selectingATabRestoresItsCursorLine() throws {
        defer { cleanUp() }
        let a = try makeFile("a.py")
        let b = try makeFile("b.py")
        let workspace = makeWorkspace()
        workspace.open(a)
        let idA = try id(of: a, in: workspace)
        workspace.rememberViewState(EditorViewState(selectionLocation: 80, line: 12, scrollY: 0), for: idA)
        workspace.open(b)
        #expect(workspace.cursorLine == 1)
        workspace.select(idA)
        #expect(workspace.cursorLine == 12)

        // Onglet actif restauré au lancement suivant avec sa ligne.
        let relaunched = makeWorkspace()
        #expect(relaunched.selected?.url == a)
        #expect(relaunched.cursorLine == 12)
    }

    @Test func positionIsKeptAfterClosingAndReopening() throws {
        defer { cleanUp() }
        let a = try makeFile("a.py")
        let workspace = makeWorkspace()
        workspace.open(a)
        let state = EditorViewState(selectionLocation: 30, line: 4, scrollY: 12)
        workspace.rememberViewState(state, for: try id(of: a, in: workspace))
        workspace.close(try id(of: a, in: workspace))
        #expect(workspace.documents.isEmpty)
        workspace.open(a)
        #expect(workspace.viewState(for: try id(of: a, in: workspace)) == state)
        #expect(workspace.cursorLine == 4)
    }

    @Test func renamingMovesThePosition() throws {
        defer { cleanUp() }
        let folder = directory.appending(path: "src", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = try makeFile("src/a.py")
        let workspace = makeWorkspace()
        workspace.open(a)
        let state = EditorViewState(selectionLocation: 10, line: 2, scrollY: 0)
        workspace.rememberViewState(state, for: try id(of: a, in: workspace))

        workspace.rename(folder, to: "lib")
        let moved = directory.appending(path: "lib/a.py").standardizedFileURL
        #expect(workspace.documents.first?.url == moved)
        #expect(workspace.viewState(for: try id(of: moved, in: workspace)) == state)

        let relaunched = makeWorkspace()
        #expect(relaunched.viewState(for: try id(of: moved, in: relaunched)) == state)
    }

    @Test func oldestPositionsAreForgotten() throws {
        defer { cleanUp() }
        let limit = WorkspaceSession.viewStateLimit
        let workspace = makeWorkspace()
        var urls: [URL] = []
        for index in 0...limit {
            let url = try makeFile("f\(index).txt", lines: 2)
            urls.append(url)
            workspace.open(url)
            let used = Date(timeIntervalSince1970: 1_000_000 + Double(index))
            workspace.rememberViewState(
                EditorViewState(selectionLocation: 1, line: 1, scrollY: 0, used: used),
                for: try id(of: url, in: workspace)
            )
        }
        workspace.saveAll()

        let relaunched = makeWorkspace()
        let oldest = try #require(urls.first)
        let newest = try #require(urls.last)
        #expect(relaunched.viewState(for: try id(of: oldest, in: relaunched)) == nil)
        #expect(relaunched.viewState(for: try id(of: newest, in: relaunched)) != nil)
        #expect(relaunched.viewState(for: try id(of: urls[1], in: relaunched)) != nil)
    }
}
