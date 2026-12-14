import Foundation
import Testing
@testable import LivePreview
@testable import Execution

@Suite("HTMLInstrumenter")
struct HTMLInstrumenterTests {
    @Test func annotatesElementsWithTheirStartLine() {
        let source = """
        <html>
        <body>
          <h1 class="titre">Bonjour</h1>
          <p>
            Texte <b>gras</b>
          </p>
          <img src="a.png" />
        </body>
        </html>
        """
        let html = HTMLInstrumenter.instrument(source).html
        #expect(html.contains(#"<body data-bc-line="2">"#))
        #expect(html.contains(#"<h1 class="titre" data-bc-line="3">"#))
        #expect(html.contains(#"<p data-bc-line="4">"#))
        #expect(html.contains(#"<b data-bc-line="5">"#))
        #expect(html.contains(#"<img src="a.png"  data-bc-line="7"/>"#))
        #expect(!html.contains(#"<html data-bc-line"#), "html/head/meta… ne sont pas annotés")
    }

    @Test func ignoresCommentsScriptsAndStyles() {
        let source = """
        <!-- <div>commentaire</div> -->
        <style>p > a { color: red }</style>
        <script>if (a < b && c > d) { document.body.innerHTML = "<div>x</div>" }</script>
        <div>ok</div>
        """
        let result = HTMLInstrumenter.instrument(source)
        #expect(result.html.contains("<!-- <div>commentaire</div> -->"))
        #expect(result.html.contains(#""<div>x</div>""#), "le contenu des scripts est intact")
        #expect(result.html.contains(#"<div data-bc-line="4">ok</div>"#))
        #expect(result.scriptSignature.contains("innerHTML"))
    }

    @Test func respectsQuotedGreaterThanInAttributes() {
        let html = HTMLInstrumenter.instrument(#"<a title="1 > 0" href='x'>lien</a>"#).html
        #expect(html == #"<a title="1 > 0" href='x' data-bc-line="1">lien</a>"#)
    }

    @Test func toleratesIncompleteMarkupWhileTyping() {
        let html = HTMLInstrumenter.instrument("<div>\n<p class=\"en-cours").html
        #expect(html == "<div data-bc-line=\"1\">\n<p class=\"en-cours")
    }

    @Test func scriptSignatureChangesOnlyWithScripts() {
        let a = HTMLInstrumenter.instrument("<p>un</p><script>let x = 1</script>")
        let b = HTMLInstrumenter.instrument("<p>deux</p><script>let x = 1</script>")
        let c = HTMLInstrumenter.instrument("<p>deux</p><script>let x = 2</script>")
        #expect(a.scriptSignature == b.scriptSignature)
        #expect(b.scriptSignature != c.scriptSignature)
    }

    @Test func keepsNonASCIIText() {
        let html = HTMLInstrumenter.instrument("<p>Été 🌞</p>").html
        #expect(html == #"<p data-bc-line="1">Été 🌞</p>"#)
    }
}

@Suite("PreviewViewport")
struct PreviewViewportTests {
    @Test func responsiveFillsAvailableSpace() {
        let viewport = PreviewViewport.fit(device: nil, landscape: false, zoom: 1, in: CGSize(width: 800, height: 600))
        #expect(viewport.frame == CGSize(width: 800, height: 600))
        #expect(viewport.pageZoom == 1)
    }

    @Test func largeDeviceIsScaledDownButKeepsCSSWidth() {
        let viewport = PreviewViewport.fit(device: CGSize(width: 1440, height: 900), landscape: false, zoom: 1, in: CGSize(width: 720, height: 900))
        #expect(viewport.frame.width == 720)
        #expect(viewport.pageZoom == 0.5)   // 720 / 0.5 = 1440 px CSS
    }

    @Test func rotationSwapsDimensions() {
        let viewport = PreviewViewport.fit(device: CGSize(width: 393, height: 852), landscape: true, zoom: 1, in: CGSize(width: 2000, height: 2000))
        #expect(viewport.frame == CGSize(width: 852, height: 393))
    }
}

@Suite("PythonReportRenderer")
struct PythonReportRendererTests {
    @Test func escapesOutputAndIncludesSections() {
        var output = PythonRunOutput()
        output.apply(.stdout("<b>pas du html</b>\n"))
        output.apply(.message(.variables([VariableSnapshot(name: "x", type: "int", repr: "42")])))
        output.apply(.message(.turtle(svg: "<svg data-bc-line=\"3\"></svg>")))
        let html = PythonReportRenderer.render(output).html
        #expect(html.contains("&lt;b&gt;pas du html&lt;/b&gt;"))
        #expect(html.contains("<svg data-bc-line=\"3\"></svg>"))
        #expect(html.contains("<th>x</th>"))
    }

    @Test func showsFirstRowsOfDataTables() {
        let rows = (0..<30).map { ["\($0)", "<nom\($0)>"] }
        let table = DataTable(columns: ["n", "nom"], kinds: [.number, .text],
                              index: (0..<30).map { "r\($0)" }, rows: rows,
                              totalRows: 1000, totalColumns: 2)
        var output = PythonRunOutput()
        output.apply(.message(.variables([
            VariableSnapshot(name: "df", type: "DataFrame", repr: "…", table: table),
        ])))
        let html = PythonReportRenderer.render(output).html
        #expect(html.contains("class=\"dataframe\""))
        #expect(html.contains("df · 1000 × 2"))
        #expect(html.contains("&lt;nom19&gt;"))
        #expect(!html.contains("&lt;nom20&gt;"))
        #expect(html.contains("<td class=\"num\">7</td>"))
        #expect(html.contains("<th class=\"index\">r3</th>"))
        #expect(html.contains("1000"))
    }

    @Test func embedsPlotlyOnceAndDrawsEachFigure() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent("bc-plotly-\(UUID()).js")
        try "window.Plotly = {newPlot: function () {}}; // </script>".write(to: library, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: library) }
        var output = PythonRunOutput()
        for title in ["a</script>", "b"] {
            output.apply(.message(.image(RenderedImage(
                format: "plotly", data: #"{"data": [], "layout": {"title": "\#(title)"}}"#, source: library.path))))
        }
        let html = PythonReportRenderer.render(output).html
        #expect(html.components(separatedBy: "window.Plotly = ").count == 2, "plotly.js une seule fois")
        #expect(html.components(separatedBy: "Plotly.newPlot(div").count == 3)
        #expect(!html.contains("a</script>"))
        #expect(!html.contains("// </script>"))
    }

    @Test func plotlyWithoutLibraryShowsMessage() {
        var output = PythonRunOutput()
        output.apply(.message(.image(RenderedImage(format: "plotly", data: "{}", source: "/nulle/part.js"))))
        let html = PythonReportRenderer.render(output).html
        #expect(html.contains("plotly.js"))
        #expect(!html.contains("<script>window"))
    }
}
