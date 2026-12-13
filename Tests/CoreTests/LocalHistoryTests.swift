import Foundation
import Testing
@testable import Core

@Suite("Historique local")
struct LocalHistoryTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "bc-history-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let file = URL(filePath: "/tmp/projet/main.py")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func recordsAndListsNewestFirst() {
        let history = LocalHistory(root: root)
        defer { history.clearAll() }
        #expect(history.record("a = 1", for: file, reason: .opened, now: start))
        #expect(history.record("a = 2", for: file, reason: .beforeAI, now: start.addingTimeInterval(10)))
        let entries = history.entries(for: file)
        #expect(entries.count == 2)
        #expect(entries.first?.reason == .beforeAI)
        #expect(entries.last?.reason == .opened)
        #expect(entries.first.flatMap(history.text(of:)) == "a = 2")
        #expect(history.totalSize() > 0)
    }

    @Test func skipsIdenticalText() {
        let history = LocalHistory(root: root)
        defer { history.clearAll() }
        #expect(history.record("x", for: file, reason: .opened, now: start))
        #expect(!history.record("x", for: file, reason: .saved, now: start.addingTimeInterval(500)))
        #expect(history.entries(for: file).count == 1)
    }

    @Test func coalescesCloseSaves() {
        let history = LocalHistory(root: root)
        defer { history.clearAll() }
        history.record("v1", for: file, reason: .saved, now: start)
        history.record("v2", for: file, reason: .saved, now: start.addingTimeInterval(30))
        let merged = history.entries(for: file)
        #expect(merged.count == 1)
        #expect(merged.first.flatMap(history.text(of:)) == "v2")
        #expect(merged.first?.created == start)
        // Après la fenêtre de regroupement, une nouvelle copie est créée.
        history.record("v3", for: file, reason: .saved, now: start.addingTimeInterval(200))
        #expect(history.entries(for: file).count == 2)
    }

    @Test func keepsAtMostMaxEntries() {
        let history = LocalHistory(root: root, maxEntries: 3)
        defer { history.clearAll() }
        for index in 0..<6 {
            history.record("v\(index)", for: file, reason: .opened, now: start.addingTimeInterval(Double(index)))
        }
        let entries = history.entries(for: file)
        #expect(entries.count == 3)
        #expect(entries.first.flatMap(history.text(of:)) == "v5")
        #expect(entries.last.flatMap(history.text(of:)) == "v3")
    }

    @Test func ignoresLargeFilesAndClears() {
        let history = LocalHistory(root: root, maxBytes: 10)
        defer { history.clearAll() }
        #expect(!history.record(String(repeating: "x", count: 50), for: file, reason: .opened, now: start))
        #expect(history.record("petit", for: file, reason: .opened, now: start))
        let other = URL(filePath: "/tmp/projet/autre.py")
        history.record("b", for: other, reason: .opened, now: start)
        history.clear(for: file)
        #expect(history.entries(for: file).isEmpty)
        #expect(history.entries(for: other).count == 1)
    }
}
