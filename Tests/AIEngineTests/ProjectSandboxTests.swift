import Foundation
import Testing
@testable import AIEngine

@Suite("Accès confiné au projet")
struct ProjectSandboxTests {
    private let base: URL
    private let project: URL

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("bc-sandbox-\(UUID().uuidString)")
        project = base.appendingPathComponent("projet")
        let fm = FileManager.default
        try fm.createDirectory(at: project.appendingPathComponent("src"), withIntermediateDirectories: true)
        try fm.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: project.appendingPathComponent("__pycache__"), withIntermediateDirectories: true)
        try "print('main')\n".write(to: project.appendingPathComponent("main.py"), atomically: true, encoding: .utf8)
        try "def f(): pass\n".write(to: project.appendingPathComponent("src/util.py"), atomically: true, encoding: .utf8)
        try "secret".write(to: base.appendingPathComponent("dehors.txt"), atomically: true, encoding: .utf8)
        try Data([0x50, 0x00, 0x01]).write(to: project.appendingPathComponent("image.bin"))
        try fm.createSymbolicLink(at: project.appendingPathComponent("lien"), withDestinationURL: base.appendingPathComponent("dehors.txt"))
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: base) }

    @Test func readsFilesInsideProject() throws {
        defer { cleanUp() }
        let sandbox = ProjectSandbox(root: project)
        #expect(try sandbox.readText("main.py") == "print('main')\n")
        #expect(try sandbox.readText("src/util.py") == "def f(): pass\n")
        #expect(try sandbox.readText(project.appendingPathComponent("main.py").path) == "print('main')\n")
    }

    @Test func refusesPathsOutsideProject() {
        defer { cleanUp() }
        let sandbox = ProjectSandbox(root: project)
        for path in ["../dehors.txt", "src/../../dehors.txt", base.appendingPathComponent("dehors.txt").path, "/etc/hosts", "~/.zshrc", "lien"] {
            #expect(throws: ProjectSandbox.Failure.self, "\(path)") { try sandbox.readText(path) }
        }
        #expect(throws: ProjectSandbox.Failure.outsideProject("lien")) { try sandbox.resolve("lien") }
    }

    @Test func refusesBinaryAndMissingFiles() {
        defer { cleanUp() }
        let sandbox = ProjectSandbox(root: project)
        #expect(throws: ProjectSandbox.Failure.notText("image.bin")) { try sandbox.readText("image.bin") }
        #expect(throws: ProjectSandbox.Failure.self) { try sandbox.readText("absent.py") }
    }

    @Test func truncatesLongFiles() throws {
        defer { cleanUp() }
        try String(repeating: "é", count: 5000).write(to: project.appendingPathComponent("long.txt"), atomically: true, encoding: .utf8)
        let sandbox = ProjectSandbox(root: project, maxReadBytes: 1001)
        let text = try sandbox.readText("long.txt")
        #expect(text.hasSuffix("\n[…]"))
        #expect(text.utf8.count <= 1001 + 6)
    }

    @Test func listsWithoutHiddenOrIgnored() throws {
        defer { cleanUp() }
        let sandbox = ProjectSandbox(root: project)
        let items = try sandbox.list("")
        #expect(items.contains("main.py"))
        #expect(items.contains("src/"))
        #expect(!items.contains { $0.hasPrefix(".git") || $0.hasPrefix("__pycache__") })
        #expect(try sandbox.list("src") == ["util.py"])
        #expect(throws: ProjectSandbox.Failure.self) { try sandbox.list("..") }
    }
}
