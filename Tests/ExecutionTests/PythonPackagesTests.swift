import Foundation
import Testing
@testable import Execution

@Suite("PythonPackages — noms et chemins")
struct PythonPackagesNameTests {
    @Test func findsMissingModule() {
        #expect(PythonPackages.missingModule(in: "No module named 'cv2'") == "cv2")
        #expect(PythonPackages.missingModule(in: "No module named 'google.protobuf'") == "google")
        #expect(PythonPackages.missingModule(in: "division by zero") == nil)
    }

    @Test func suggestsPipPackage() {
        #expect(PythonPackages.suggestedPackage(forModule: "cv2") == "opencv-python")
        #expect(PythonPackages.suggestedPackage(forModule: "PIL") == "pillow")
        #expect(PythonPackages.suggestedPackage(forModule: "requests") == "requests")
    }

    @Test func validatesSpecs() {
        #expect(PythonPackages.isValidSpec("requests"))
        #expect(PythonPackages.isValidSpec("rich[jupyter]>=13.7"))
        #expect(PythonPackages.isValidSpec("numpy==2.1.0"))
        #expect(!PythonPackages.isValidSpec("--index-url"))
        #expect(!PythonPackages.isValidSpec("-r"))
        #expect(!PythonPackages.isValidSpec("a b"))
        #expect(!PythonPackages.isValidSpec("../evil"))
        #expect(!PythonPackages.isValidSpec("git+https://x"))
        #expect(!PythonPackages.isValidName("rich>=1"))
    }

    @Test func splitsUserInput() {
        #expect(PythonPackages.specs(from: "requests rich, flask\nnumpy==2") == ["requests", "rich", "flask", "numpy==2"])
        #expect(PythonPackages.specs(from: "   ").isEmpty)
    }

    @Test func refusesInvalidInstallWithoutLaunching() async {
        let packages = PythonPackages(interpreter: URL(filePath: "/nonexistent/python3"), version: "3.13",
                                      root: Self.temporaryFolder())
        var caught: (any Error)?
        do {
            for try await _ in packages.install(["--index-url=http://x"], into: .user) {}
        } catch { caught = error }
        #expect(caught as? PythonPackages.Failure == .invalidName("--index-url=http://x"))
    }

    @Test func refusesToRemovePackageThatIsNotInUserFolder() async {
        let packages = PythonPackages(interpreter: URL(filePath: "/nonexistent/python3"), version: "3.13",
                                      root: Self.temporaryFolder())
        var caught: (any Error)?
        do {
            for try await _ in packages.uninstall("numpy", from: .user) {}
        } catch { caught = error }
        #expect(caught as? PythonPackages.Failure == .notInstalledHere("numpy"))
    }

    @Test func readsInstalledNamesFromDistInfo() throws {
        let folder = Self.temporaryFolder()
        for entry in ["Foo_Bar-1.2.dist-info", "requests-2.32.3.dist-info", "requests", "notes.txt"] {
            try FileManager.default.createDirectory(at: folder.appending(path: entry), withIntermediateDirectories: true)
        }
        #expect(try PythonPackages.installedNames(in: folder) == ["foo-bar", "requests"])
    }

    @Test func findsProjectEnvironmentOfSameVersion() throws {
        let project = Self.temporaryFolder()
        let venv = project.appending(path: ".venv")
        try Self.makeFakeEnvironment(at: venv, version: "3.13")
        let packages = PythonPackages(interpreter: URL(filePath: "/usr/bin/true"), version: "3.13",
                                      root: Self.temporaryFolder())
        let environment = try #require(packages.projectEnvironment(in: project))
        #expect(environment.sitePackages.path.hasSuffix(".venv/lib/python3.13/site-packages"))
        #expect(packages.searchPaths(project: project) == [environment.sitePackages])

        let other = PythonPackages(interpreter: URL(filePath: "/usr/bin/true"), version: "3.12",
                                   root: Self.temporaryFolder())
        #expect(other.projectEnvironment(in: project) == nil, "Version différente : venv ignoré")
        #expect(other.searchPaths(project: project).isEmpty)
    }

    static func makeFakeEnvironment(at root: URL, version: String) throws {
        let site = root.appending(path: "lib/python\(version)/site-packages")
        try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try "home = /usr/bin\nversion = \(version).1\n".write(to: root.appending(path: "pyvenv.cfg"), atomically: true, encoding: .utf8)
    }

    static func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "bc-packages-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Avec un vrai Python (sans réseau).
@Suite("PythonPackages — vrai Python", .enabled(if: PythonLocator.defaultInterpreter() != nil, "Python introuvable"))
struct PythonPackagesProcessTests {
    let interpreter = PythonLocator.defaultInterpreter()!

    @Test func extraPathsAreImportableFromRunner() async throws {
        let folder = PythonPackagesNameTests.temporaryFolder()
        try "VALUE = 'paquet trouvé'\n".write(to: folder.appending(path: "bc_extra_mod.py"), atomically: true, encoding: .utf8)
        let runner = PythonRunner(interpreter: interpreter)
        var output = PythonRunOutput()
        let request = PythonRunRequest(code: "import bc_extra_mod\nprint(bc_extra_mod.VALUE)", safeMode: true,
                                       timeout: .seconds(10), workingDirectory: FileManager.default.temporaryDirectory,
                                       extraPaths: [folder])
        for await event in runner.run(request) { output.apply(event) }
        #expect(output.stdout == "paquet trouvé\n")
    }

    @Test func listsAndRemovesUserPackageOffline() async throws {
        let packages = try #require(PythonPackages.load(interpreter: interpreter, root: PythonPackagesNameTests.temporaryFolder()))
        // Paquet minimal écrit à la main (pas de réseau) : module + dist-info avec RECORD.
        let site = packages.userSitePackages
        let info = site.appending(path: "bc_fake-1.0.dist-info")
        try FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
        try "x = 1\n".write(to: site.appending(path: "bc_fake.py"), atomically: true, encoding: .utf8)
        try "Metadata-Version: 2.1\nName: bc-fake\nVersion: 1.0\n".write(to: info.appending(path: "METADATA"), atomically: true, encoding: .utf8)
        try "pip\n".write(to: info.appending(path: "INSTALLER"), atomically: true, encoding: .utf8)
        try "bc_fake.py,,\nbc_fake-1.0.dist-info/METADATA,,\nbc_fake-1.0.dist-info/INSTALLER,,\nbc_fake-1.0.dist-info/RECORD,,\n"
            .write(to: info.appending(path: "RECORD"), atomically: true, encoding: .utf8)

        guard (try? await PythonPackages.capture(interpreter, ["-I", "-m", "pip", "--version"])) != nil else { return }

        let listed = try await packages.list(.user)
        #expect(listed == [InstalledPackage(name: "bc-fake", version: "1.0")])

        for try await _ in packages.uninstall("bc-fake", from: .user) {}
        #expect(!FileManager.default.fileExists(atPath: site.appending(path: "bc_fake.py").path))
        #expect(try await packages.list(.user).isEmpty)
    }

    @Test func createsProjectEnvironment() async throws {
        let packages = try #require(PythonPackages.load(interpreter: interpreter, root: PythonPackagesNameTests.temporaryFolder()))
        let project = PythonPackagesNameTests.temporaryFolder()
        for try await _ in packages.createEnvironment(in: project) {}
        let environment = try #require(packages.projectEnvironment(in: project))
        #expect(FileManager.default.isExecutableFile(atPath: environment.python.path))
        let listed = try await packages.list(.environment(environment))
        #expect(listed.contains { $0.name == "pip" })
        try? FileManager.default.removeItem(at: project)
    }
}
