import Foundation
import Testing
@testable import Workbench

/// Éditeur scindé : second volet, choix du document, fermeture.
@MainActor
@Suite("Éditeur scindé")
struct SplitEditorTests {
    let directory: URL
    let defaults: UserDefaults
    let suiteName = "SplitEditorTests-\(UUID().uuidString)"

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appending(path: "SplitEditorTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set([String](), forKey: "BetterCoding.openFiles")
    }

    private func cleanUp() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeWorkspace() -> WorkspaceSession {
        WorkspaceSession(scratchDirectory: directory.appending(path: "Scratch"), defaults: defaults)
    }

    private func makeFile(_ name: String, text: String = "print('hi')\n") throws -> URL {
        let url = directory.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.standardizedFileURL
    }

    @Test func toggleOpensTheActiveDocumentThenCloses() throws {
        defer { cleanUp() }
        let workspace = makeWorkspace()
        #expect(workspace.open(try makeFile("a.py")))
        #expect(workspace.splitDocument == nil)
        workspace.toggleSplit()
        #expect(workspace.splitID == workspace.selectedID)
        workspace.toggleSplit()
        #expect(workspace.splitID == nil)
    }

    @Test func secondPaneCanShowAnotherDocument() throws {
        defer { cleanUp() }
        let workspace = makeWorkspace()
        let a = try makeFile("a.py")
        let b = try makeFile("b.html", text: "<p>b</p>\n")
        #expect(workspace.open(a))
        #expect(workspace.open(b))
        workspace.toggleSplit()
        let idA = try #require(workspace.documents.first { $0.url == a }).id
        workspace.showInSplit(idA)
        #expect(workspace.splitDocument?.url == a)
        #expect(workspace.selected?.url == b)
        // Un identifiant inconnu ne change rien.
        workspace.showInSplit(UUID())
        #expect(workspace.splitDocument?.url == a)
    }

    @Test func closingTheDocumentClosesThePane() throws {
        defer { cleanUp() }
        let workspace = makeWorkspace()
        #expect(workspace.open(try makeFile("a.py")))
        #expect(workspace.open(try makeFile("b.py")))
        workspace.toggleSplit()
        let id = try #require(workspace.splitID)
        workspace.close(id)
        #expect(workspace.splitID == nil)
    }

    @Test func editsInOnePaneReachTheOther() throws {
        defer { cleanUp() }
        let workspace = makeWorkspace()
        #expect(workspace.open(try makeFile("a.py")))
        workspace.toggleSplit()
        let id = try #require(workspace.splitID)
        workspace.updateText("print('changé')\n", for: id)
        #expect(workspace.selected?.text == "print('changé')\n")
        #expect(workspace.splitDocument?.text == "print('changé')\n")
    }

    @Test func notebooksStayOutOfTheSecondPane() throws {
        defer { cleanUp() }
        let workspace = makeWorkspace()
        let notebook = #"{"cells": [], "metadata": {}, "nbformat": 4, "nbformat_minor": 5}"#
        #expect(workspace.open(try makeFile("n.ipynb", text: notebook)))
        workspace.toggleSplit()
        #expect(workspace.splitID == nil)
        #expect(workspace.open(try makeFile("a.py")))
        let notebookID = try #require(workspace.documents.first { $0.name == "n.ipynb" }).id
        workspace.select(notebookID)
        workspace.toggleSplit()
        #expect(workspace.splitDocument?.name == "a.py")
        workspace.showInSplit(notebookID)
        #expect(workspace.splitDocument?.name == "a.py")
    }
}
