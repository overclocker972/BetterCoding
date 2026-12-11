import Foundation
import Testing
@testable import Core

@Suite("Fichiers du projet")
struct ProjectFilesTests {
    /// Dossier temporaire propre à chaque test.
    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "BCTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func listsFoldersFirstInNaturalOrderAndSkipsNoise() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["file10.py", "file2.py", "README.md", ".hidden", ".gitignore"] {
            try Data().write(to: root.appending(path: name))
        }
        for name in ["src", ".git", "__pycache__", "assets"] {
            try FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: false)
        }
        let names = ProjectFiles.children(of: root).map(\.name)
        #expect(names == ["assets", "src", ".gitignore", "file2.py", "file10.py", "README.md"])
    }

    @Test func rejectsInvalidNames() {
        for name in ["", "  ", ".", "..", "a/b", "a:b"] {
            #expect(throws: ProjectFiles.FileError.invalidName) { try ProjectFiles.validate(name: name) }
        }
        #expect((try? ProjectFiles.validate(name: "  main.py ")) == "main.py")
    }

    @Test func createsRenamesAndRefusesDuplicates() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try ProjectFiles.create(name: "a.py", in: root, isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(throws: ProjectFiles.FileError.alreadyExists("a.py")) {
            try ProjectFiles.create(name: "a.py", in: root, isDirectory: false)
        }
        let folder = try ProjectFiles.create(name: "lib", in: root, isDirectory: true)
        #expect(ProjectFiles.children(of: root).first == ProjectItem(url: folder, isDirectory: true))
        let renamed = try ProjectFiles.rename(file, to: "b.py")
        #expect(renamed.lastPathComponent == "b.py")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func readsTextAndRefusesBinary() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = root.appending(path: "t.py")
        try "print('é')\n".write(to: text, atomically: true, encoding: .utf8)
        #expect(try ProjectFiles.readText(at: text) == "print('é')\n")
        let binary = root.appending(path: "b.bin")
        try Data([0x89, 0x50, 0x00, 0x01]).write(to: binary)
        #expect(throws: ProjectFiles.FileError.notText) { try ProjectFiles.readText(at: binary) }
    }

    @Test func detectsDescendants() {
        let root = URL(filePath: "/tmp/projet", directoryHint: .isDirectory)
        #expect(ProjectFiles.isInside(URL(filePath: "/tmp/projet/src/a.py"), root))
        #expect(ProjectFiles.isInside(URL(filePath: "/tmp/projet"), root))
        #expect(!ProjectFiles.isInside(URL(filePath: "/tmp/projet2/a.py"), root))
    }
}
