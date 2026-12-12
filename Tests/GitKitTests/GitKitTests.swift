import Foundation
import Testing
@testable import GitKit

@Suite("Statut porcelain")
struct GitStatusParsingTests {
    private func parse(_ fields: [String]) -> GitSnapshot {
        GitSnapshot.parse(porcelain: Data((fields.joined(separator: "\0") + "\0").utf8))
    }

    @Test func branchWithUpstreamAndCounts() {
        let snapshot = parse(["## main...origin/main [ahead 2, behind 1]"])
        #expect(snapshot.branch == "main")
        #expect(snapshot.upstream == "origin/main")
        #expect(snapshot.ahead == 2)
        #expect(snapshot.behind == 1)
        #expect(snapshot.hasCommits)
        #expect(snapshot.changes.isEmpty)
    }

    @Test func newRepositoryAndDetachedHead() {
        let fresh = parse(["## No commits yet on main", "?? a.py"])
        #expect(fresh.branch == "main")
        #expect(!fresh.hasCommits)
        #expect(fresh.changes == [GitFileChange(path: "a.py", unstaged: .untracked)])

        let detached = parse(["## HEAD (no branch)"])
        #expect(detached.branch == nil)
    }

    @Test func stagedUnstagedAndBoth() {
        let snapshot = parse(["## dev", "M  staged.py", " M work.py", "MM both.py", "A  new.py", " D gone.py"])
        #expect(snapshot.branch == "dev")
        #expect(snapshot.upstream == nil)
        let byPath = Dictionary(uniqueKeysWithValues: snapshot.changes.map { ($0.path, $0) })
        #expect(byPath["staged.py"]?.staged == .modified)
        #expect(byPath["staged.py"]?.unstaged == nil)
        #expect(byPath["work.py"]?.staged == nil)
        #expect(byPath["work.py"]?.unstaged == .modified)
        #expect(byPath["both.py"]?.staged == .modified && byPath["both.py"]?.unstaged == .modified)
        #expect(byPath["new.py"]?.displayKind == .added)
        #expect(byPath["gone.py"]?.displayKind == .deleted)
        #expect(Set(snapshot.staged.map(\.path)) == ["staged.py", "both.py", "new.py"])
        #expect(Set(snapshot.unstaged.map(\.path)) == ["work.py", "both.py", "gone.py"])
    }

    @Test func renameReadsOriginalPathAndSpaces() {
        let snapshot = parse(["## main", "R  dossier/nouveau nom.py", "ancien.py", "?? é è.txt"])
        #expect(snapshot.changes.count == 2)
        let renamed = snapshot.changes.first { $0.staged == .renamed }
        #expect(renamed?.path == "dossier/nouveau nom.py")
        #expect(renamed?.originalPath == "ancien.py")
        #expect(renamed?.fileName == "nouveau nom.py")
        #expect(snapshot.changes.contains { $0.path == "é è.txt" && $0.isUntracked })
    }

    @Test func conflicts() {
        let snapshot = parse(["## main", "UU a.py", "AA b.py"])
        #expect(snapshot.changes.allSatisfy { $0.isConflicted })
        #expect(snapshot.staged.isEmpty)
        #expect(snapshot.unstaged.count == 2)
        #expect(snapshot.changes.first?.displayKind.letter == "!")
    }
}

@Suite("Différences ligne à ligne")
struct LineDiffTests {
    @Test func identicalTexts() {
        #expect(LineChanges.compute(base: "a\nb\n", current: "a\nb\n").isEmpty)
    }

    @Test func addedLines() {
        let changes = LineChanges.compute(base: "a\nb\n", current: "a\nx\ny\nb\n")
        #expect(changes == LineChanges(added: [1 ..< 3]))
    }

    @Test func newFileIsAllAdded() {
        let changes = LineChanges.compute(base: "", current: "a\nb")
        #expect(changes == LineChanges(added: [0 ..< 2]))
    }

    @Test func modifiedLine() {
        let changes = LineChanges.compute(base: "a\nb\nc\n", current: "a\nB\nc\n")
        #expect(changes == LineChanges(modified: [1 ..< 2]))
    }

    @Test func deletedLines() {
        let middle = LineChanges.compute(base: "a\nb\nc\nd\n", current: "a\nd\n")
        #expect(middle == LineChanges(deleted: [1]))
        let end = LineChanges.compute(base: "a\nb", current: "a")
        #expect(end == LineChanges(deleted: [1]))
    }

    @Test func severalHunks() {
        let base = "1\n2\n3\n4\n5\n6\n7\n8\n"
        let current = "1\nnew\n2\n3\nX\n5\n6\n8\n"
        let changes = LineChanges.compute(base: base, current: current)
        #expect(changes.added == [1 ..< 2])
        #expect(changes.modified == [4 ..< 5])
        #expect(changes.deleted == [7])
        let marks = changes.marks(lineCount: 9)
        #expect(marks[1] == .added && marks[4] == .modified && marks[0] == .none)
    }

    @Test func hugeRewriteFallsBackToModified() {
        let base = (0 ..< 3000).map { "a\($0)" }.joined(separator: "\n")
        let current = (0 ..< 3000).map { "b\($0)" }.joined(separator: "\n")
        let changes = LineChanges.compute(base: base, current: current, limit: 4000)
        #expect(changes == LineChanges(modified: [0 ..< 3000]))
    }
}

@Suite("Dépôt réel", .enabled(if: GitCommand.executable != nil))
struct GitRepositoryTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gitkit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    @Test func fullCycle() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await GitRepository.discover(from: folder) == nil)

        let repository = try await GitRepository.initialize(at: folder)
        #expect(repository.root.path == folder.path)
        // Identité locale au dépôt de test (la machine peut ne pas en avoir).
        _ = try await GitCommand.run(["config", "user.name", "Test"], in: folder)
        _ = try await GitCommand.run(["config", "user.email", "test@example.invalid"], in: folder)
        _ = try await GitCommand.run(["config", "commit.gpgsign", "false"], in: folder)

        let sub = folder.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try "print(1)\n".write(to: sub.appendingPathComponent("main.py"), atomically: true, encoding: .utf8)
        #expect(await GitRepository.discover(from: sub) == repository)
        #expect(repository.relativePath(of: sub.appendingPathComponent("main.py")) == "src/main.py")

        var snapshot = try await repository.status()
        #expect(!snapshot.hasCommits)
        #expect(snapshot.branch == "main")
        #expect(snapshot.changes.map(\.path) == ["src/main.py"])
        #expect(snapshot.changes.first?.isUntracked == true)

        try await repository.stage(["src/main.py"])
        snapshot = try await repository.status()
        #expect(snapshot.staged.map(\.path) == ["src/main.py"])
        try await repository.unstage(["src/main.py"], hasCommits: false)
        let value1 = try await repository.status().staged
        #expect(value1.isEmpty)

        try await repository.stageAll()
        _ = try await repository.commit(message: "Premier commit\n\nAvec des accents : é")
        snapshot = try await repository.status()
        #expect(snapshot.hasCommits)
        #expect(snapshot.changes.isEmpty)
        #expect(await repository.headContent(of: "src/main.py") == "print(1)\n")
        #expect(await repository.headContent(of: "absent.py") == nil)

        try "print(2)\n".write(to: sub.appendingPathComponent("main.py"), atomically: true, encoding: .utf8)
        snapshot = try await repository.status()
        #expect(snapshot.unstaged.first?.unstaged == .modified)
        try await repository.stage(["src/main.py"])
        try await repository.unstage(["src/main.py"])
        let value2 = try await repository.status().unstaged
        #expect(value2.count == 1)
        try await repository.discard(["src/main.py"])
        let value3 = try await repository.status().changes
        #expect(value3.isEmpty)

        try await repository.createBranch("essai")
        let value4 = try await repository.status().branch
        #expect(value4 == "essai")
        let value5 = try await repository.branches()
        #expect(value5 == ["essai", "main"])
        try await repository.switchBranch(to: "main")
        let value6 = try await repository.status().branch
        #expect(value6 == "main")

        await #expect(throws: GitError.self) { _ = try await repository.commit(message: "rien") }
    }

    @Test func branchNames() {
        #expect(GitRepository.isValidBranchName("feature/login"))
        #expect(!GitRepository.isValidBranchName("mauvais nom"))
        #expect(!GitRepository.isValidBranchName("a..b"))
        #expect(!GitRepository.isValidBranchName("-x"))
        #expect(!GitRepository.isValidBranchName(""))
    }
}
