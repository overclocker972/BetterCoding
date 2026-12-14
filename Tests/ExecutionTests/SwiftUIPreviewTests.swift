import Foundation
import Testing
@testable import Execution

@Suite("Réécriture SwiftUI")
struct SwiftUIPreviewSourceTests {
    func lines(_ text: String) -> Int { text.split(separator: "\n", omittingEmptySubsequences: false).count }

    @Test func turnsPreviewIntoView() throws {
        let code = """
        import SwiftUI

        struct Badge: View {
            var body: some View { Text("hi") }
        }

        #Preview {
            Badge()
                .padding()
        }
        """
        let result = try #require(SwiftUIPreviewSource.rewrite(code))
        #expect(result.rootType == "__BCPreview0")
        #expect(result.previewNames == [nil])
        #expect(result.source.contains("struct __BCPreview0: View { var body: some View {"))
        #expect(result.source.contains("} }"))
        #expect(!result.source.contains("#Preview"))
        #expect(lines(result.source) == lines(code))
    }

    @Test func keepsNamesAndSelectsPreview() throws {
        let code = """
        import SwiftUI
        #Preview("Clair") { Text("a") }
        #Preview("Sombre",
                 traits: .sizeThatFitsLayout) {
            Text("b")
        }
        """
        let first = try #require(SwiftUIPreviewSource.rewrite(code))
        #expect(first.previewNames == ["Clair", "Sombre"])
        #expect(first.previewTypes == ["__BCPreview0", "__BCPreview1"])
        #expect(first.rootType == "__BCPreview0")
        let second = try #require(SwiftUIPreviewSource.rewrite(code, selecting: 1))
        #expect(second.rootType == "__BCPreview1")
        #expect(lines(second.source) == lines(code))
        let tooFar = try #require(SwiftUIPreviewSource.rewrite(code, selecting: 9))
        #expect(tooFar.rootType == "__BCPreview1")
    }

    @Test func movesPreviewableIntoProperties() throws {
        let code = """
        import SwiftUI
        #Preview {
            @Previewable @State var count = 0 // compteur
            Button("\\(count)") { count += 1 }
        }
        """
        let result = try #require(SwiftUIPreviewSource.rewrite(code))
        #expect(result.source.contains("struct __BCPreview0: View { @State var count = 0; var body: some View {"))
        #expect(!result.source.contains("@Previewable"))
        #expect(result.source.contains("// compteur"))
        #expect(lines(result.source) == lines(code))
    }

    @Test func removesMainAndPrefersContentView() throws {
        let code = """
        import SwiftUI
        @main
        struct MyApp: App {
            var body: some Scene { WindowGroup { ContentView() } }
        }
        struct Header: View { var body: some View { Text("h") } }
        struct ContentView: View { var body: some View { Header() } }
        """
        let result = try #require(SwiftUIPreviewSource.rewrite(code))
        #expect(result.rootType == "ContentView")
        #expect(!result.source.contains("@main"))
        #expect(result.source.contains("struct MyApp: App"))
        #expect(result.previewTypes.isEmpty)
    }

    @Test func picksFirstViewWithoutContentView() throws {
        let code = """
        import SwiftUI
        struct Model: Equatable {}
        struct Card: Equatable, View { var body: some View { Text("c") } }
        """
        #expect(SwiftUIPreviewSource.rewrite(code)?.rootType == "Card")
    }

    @Test func ignoresStringsAndComments() throws {
        let code = ##"""
        import SwiftUI
        // #Preview { Text("commentaire") }
        /* @main /* imbriqué */ struct Fake: View {} */
        let s = "#Preview { }"
        let r = #"@main "\#(1 + 1)" #Preview"#
        let m = """
        struct Hidden: View {
        """
        struct Real: View { var body: some View { Text("\(s.count) @main") } }
        """##
        let result = try #require(SwiftUIPreviewSource.rewrite(code))
        #expect(result.rootType == "Real")
        #expect(result.previewTypes.isEmpty)
        #expect(result.source == code)
    }

    @Test func refusesCodeWithoutView() {
        #expect(SwiftUIPreviewSource.rewrite("import SwiftUI\nlet x = 1\n") == nil)
        #expect(!SwiftUIPreviewSource.isPreviewable("import SwiftUI\nlet x = 1\n"))
        #expect(!SwiftUIPreviewSource.isPreviewable("struct A: View { var body: some View { EmptyView() } }"))
        #expect(SwiftUIPreviewSource.isPreviewable("import SwiftUI\nstruct A: View { var body: some View { EmptyView() } }"))
    }

    @Test func swiftUIUsesNativeWindow() {
        #expect(InteractiveKind.swiftui.usesNativeWindow)
        #expect(InteractiveKind.swiftui.rawValue == "swiftui")
    }
}

/// Vraie compilation : la vue s'ouvre dans une fenêtre et se ferme quand l'app le demande.
@Suite(
    "Aperçu SwiftUI compilé",
    .serialized,
    .enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/swiftc"), "swiftc absent")
)
struct SwiftUIPreviewRunnerTests {
    func open(_ code: String, sandboxed: Bool) async -> (pid: pid_t?, output: PythonRunOutput) {
        let session = SwiftUIPreviewRunner.session(
            source: code, fileName: "main.swift",
            workingDirectory: FileManager.default.temporaryDirectory, sandboxed: sandboxed
        )
        // Envoyé pendant la compilation : le canal le garde jusqu'au lancement.
        session.send(.place(x: 0, y: 0, width: 200, height: 150))
        var output = PythonRunOutput()
        var pid: pid_t?
        var sentQuit = false
        for await event in session.events {
            output.apply(event)
            if pid == nil { pid = session.processID }
            if case .stdout = event, output.stdout.contains("ready"), !sentQuit {
                sentQuit = true
                session.send(.visibility(false))
                session.send(.quit)
            }
        }
        return (pid, output)
    }

    func view(_ marker: String) -> String {
        """
        import SwiftUI

        struct Counter: View {
            @State private var count = 0
            var body: some View {
                Button("Compter \\(count)") { count += 1 }
                    .onAppear { print("ready \(marker)"); fflush(stdout) }
            }
        }

        #Preview("Compteur") {
            Counter()
        }
        """
    }

    @Test func compilesAndOpensWindow() async {
        let result = await open(view(UUID().uuidString), sandboxed: false)
        #expect(result.pid != nil)
        #expect(result.output.stdout.contains("ready"))
        #expect(result.output.exit == .exited(0))
    }

    @Test func runsSandboxed() async {
        let result = await open(view(UUID().uuidString), sandboxed: true)
        #expect(result.output.stdout.contains("ready"))
        #expect(result.output.exit == .exited(0))
    }

    @Test func reportsCompileErrorOnUserLine() async throws {
        let code = """
        import SwiftUI
        struct Broken: View {
            var body: some View {
                Text(undefinedName)
            }
        }
        """
        let result = await open(code, sandboxed: false)
        #expect(result.output.exit == .exited(1))
        let error = try #require(result.output.syntaxError)
        #expect(error.line == 4)
        #expect(error.message.contains("undefinedName"))
    }
}
