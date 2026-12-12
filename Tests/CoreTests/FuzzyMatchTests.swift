import Foundation
import Testing
@testable import Core

@Suite("Recherche approximative")
struct FuzzyMatchTests {
    @Test func lettersMustAppearInOrder() {
        #expect(FuzzyMatch.match("mn", in: "main.py")?.indices == [0, 3])
        #expect(FuzzyMatch.match("nm", in: "main.py") == nil)
        #expect(FuzzyMatch.match("xyz", in: "main.py") == nil)
        #expect(FuzzyMatch.match("toolong", in: "abc") == nil)
    }

    @Test func emptyQueryMatchesEverything() {
        #expect(FuzzyMatch.match("", in: "anything")?.score == 0)
        #expect(FuzzyMatch.match("  ", in: "x")?.indices == [])
    }

    @Test func ignoresCaseAndSpaces() {
        #expect(FuzzyMatch.match("MAIN", in: "main.py") != nil)
        #expect(FuzzyMatch.match("ma in", in: "main.py") != nil)
    }

    @Test func prefersWordStartsAndConsecutiveLetters() throws {
        let word = try #require(FuzzyMatch.match("tog", in: "Toggle sidebar")).score
        let scattered = try #require(FuzzyMatch.match("tog", in: "Stop the long run")).score
        #expect(word > scattered)

        let camel = try #require(FuzzyMatch.match("ws", in: "WorkbenchSession")).score
        let middle = try #require(FuzzyMatch.match("ws", in: "towns")).score
        #expect(camel > middle)
    }

    @Test func shorterPathsWinOnTies() throws {
        let short = try #require(FuzzyMatch.match("main", in: "main.py")).score
        let long = try #require(FuzzyMatch.match("main", in: "very/deep/folder/structure/of/the/project/main.py")).score
        #expect(short > long)
    }

    @Test func listsAllProjectFilesRecursively() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "BCTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appending(path: "src/utils"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appending(path: "node_modules/pkg"), withIntermediateDirectories: true)
        for path in ["main.py", "src/app.py", "src/utils/helpers.py", "node_modules/pkg/index.js"] {
            try Data().write(to: root.appending(path: path))
        }
        #expect(ProjectFiles.allFiles(in: root) == ["main.py", "src/app.py", "src/utils/helpers.py"])
        #expect(ProjectFiles.allFiles(in: root, limit: 2).count == 2)
    }
}
