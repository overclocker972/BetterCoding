public import Execution
public import Foundation
import Synchronization

/// Transforme le résultat d'un script en page HTML pour l'aperçu :
/// dessin turtle, figures, sortie console, erreur et variables.
public enum PythonReportRenderer {
    public static func render(_ output: PythonRunOutput, baseURL: URL? = nil) -> PreviewDocument {
        var body = ""

        if let svg = output.turtleSVG {
            body += #"<section class="visual turtle">\#(svg)</section>"#
        }
        // plotly.js (~5 Mo) n'est intégré qu'une fois par page, avant le premier graphique.
        if let plotly = output.images.first(where: { $0.format == "plotly" }) {
            if let library = PlotlyLibrary.script(at: plotly.source) {
                body += "<script>\(library)</script>"
            } else {
                let message = String(localized: "Graphique plotly : plotly.js est introuvable.", bundle: .module)
                body += #"<p class="empty">\#(escape(message))</p>"#
            }
        }
        for image in output.images {
            body += #"<section class="visual figure">\#(imageHTML(image))</section>"#
        }
        if let exception = output.exception {
            let location = exception.line.map { " — " + String(localized: "ligne \($0)", bundle: .module) } ?? ""
            body += """
            <section class="error" data-bc-line="\(exception.line ?? 0)">
              <h2>\(escape(exception.name))\(escape(location))</h2>
              <p>\(escape(exception.message))</p>
              <details><summary>\(escape(String(localized: "Trace complète", bundle: .module)))</summary><pre>\(escape(exception.traceback))</pre></details>
            </section>
            """
        }
        if !output.stdout.isEmpty || !output.stderr.isEmpty {
            body += #"<section class="console"><h3>\#(escape(String(localized: "Sortie", bundle: .module)))</h3><pre>"#
            body += escape(output.stdout)
            if !output.stderr.isEmpty { body += #"<span class="stderr">\#(escape(output.stderr))</span>"# }
            body += "</pre></section>"
        }
        if !output.variables.isEmpty {
            body += #"<section class="variables"><h3>\#(escape(String(localized: "Variables", bundle: .module)))</h3><table>"#
            for variable in output.variables {
                body += "<tr><th>\(escape(variable.name))</th><td class=\"type\">\(escape(variable.type))</td><td><code>\(escape(variable.repr))</code></td></tr>"
            }
            body += "</table></section>"
            for variable in output.variables {
                if let table = variable.table { body += tableHTML(name: variable.name, table: table) }
            }
        }
        if body.isEmpty {
            body = #"<p class="empty">\#(escape(String(localized: "Le script n'a rien affiché.", bundle: .module)))</p>"#
        }

        let html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <style>\(css)</style></head>
        <body>\(body)</body></html>
        """
        return PreviewDocument(kind: .report, html: html, baseURL: baseURL)
    }

    /// Nombre de lignes d'un tableau montrées dans le rapport (la grille complète
    /// est dans l'onglet « Variables »).
    static let previewRows = 20

    /// Petit aperçu HTML d'un DataFrame / tableau : 20 premières lignes.
    static func tableHTML(name: String, table: DataTable) -> String {
        var html = #"<section class="dataframe"><h3>\#(escape(name)) · \#(escape(table.shapeText))</h3><div class="scroll"><table>"#
        html += "<tr>"
        if table.index != nil { html += "<th></th>" }
        for column in table.columns { html += "<th>\(escape(column))</th>" }
        html += "</tr>"
        let shown = min(table.rows.count, previewRows)
        for row in 0..<shown {
            html += "<tr>"
            if let index = table.index, row < index.count {
                html += #"<th class="index">\#(escape(index[row]))</th>"#
            }
            for column in table.columns.indices {
                let numeric = table.kind(of: column) == .number
                html += numeric ? #"<td class="num">"# : "<td>"
                html += escape(table.cell(row, column)) + "</td>"
            }
            html += "</tr>"
        }
        html += "</table></div>"
        if table.totalRows > shown || table.totalColumns > table.columns.count {
            let format = String(localized: "%lld lignes sur %lld — grille complète dans l'onglet Variables.", bundle: .module)
            html += #"<p class="more">\#(escape(String(format: format, shown, table.totalRows)))</p>"#
        }
        return html + "</section>"
    }

    private static func imageHTML(_ image: RenderedImage) -> String {
        switch image.format {
        case "svg":
            // Retire l'en-tête XML/DOCTYPE pour l'insérer directement dans la page.
            if let start = image.data.range(of: "<svg") { return String(image.data[start.lowerBound...]) }
            return image.data
        case "png", "jpeg":
            return #"<img src="data:image/\#(image.format);base64,\#(image.data)" alt="">"#
        case "plotly":
            return plotlyHTML(image)
        default:
            return ""
        }
    }

    /// Graphique plotly : la figure (JSON) est dessinée par plotly.js (déjà dans la page).
    private static func plotlyHTML(_ image: RenderedImage) -> String {
        // « </ » ne doit pas fermer la balise <script> : « <\/ » reste du JSON valide.
        let figure = image.data.replacingOccurrences(of: "</", with: "<\\/")
        return #"""
        <div class="plotly"></div><script>
        (function () {
          var div = document.currentScript.previousElementSibling;
          var fig = \#(figure);
          if (window.Plotly) Plotly.newPlot(div, fig.data || [], fig.layout || {}, {responsive: true, displaylogo: false});
        })();
        </script>
        """#
    }

    static func escape(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.append(character)
            }
        }
        return result
    }

    private static let css = """
    :root { color-scheme: light dark; --bg: #ffffff; --fg: #1d1d1f; --muted: #6e6e73; --card: #f5f5f7; --line: #e5e5ea; --err: #d70015; }
    @media (prefers-color-scheme: dark) { :root { --bg: #16161b; --fg: #f2f2f7; --muted: #98989f; --card: #1f1f26; --line: #2c2c34; --err: #ff6961; } }
    html, body { margin: 0; background: var(--bg); color: var(--fg); font: 14px/1.5 -apple-system, system-ui, sans-serif; }
    body { padding: 20px; display: flex; flex-direction: column; gap: 16px; }
    section { background: var(--card); border: 1px solid var(--line); border-radius: 12px; padding: 14px 16px; }
    .visual { display: flex; justify-content: center; background: #fff; padding: 12px; }
    .visual.turtle { background: transparent; border: 0; padding: 0; }
    .visual.turtle svg { border-radius: 12px; background: #fff; box-shadow: 0 6px 24px rgba(0,0,0,.18); }
    .visual svg, .visual img { max-width: 100%; height: auto; }
    .visual .plotly { width: 100%; min-height: 420px; }
    h2, h3 { margin: 0 0 8px; font-size: 12px; text-transform: uppercase; letter-spacing: .06em; color: var(--muted); }
    .error { border-color: color-mix(in srgb, var(--err) 45%, transparent); }
    .error h2 { color: var(--err); font-size: 13px; text-transform: none; letter-spacing: 0; }
    .error p { margin: 0 0 8px; }
    pre, code { font: 12.5px/1.5 ui-monospace, "SF Mono", Menlo, monospace; }
    pre { margin: 0; white-space: pre-wrap; word-break: break-word; }
    .stderr { color: var(--err); }
    details summary { cursor: pointer; color: var(--muted); font-size: 12px; }
    table { border-collapse: collapse; width: 100%; }
    th, td { text-align: left; padding: 5px 8px; border-top: 1px solid var(--line); vertical-align: top; }
    tr:first-child th, tr:first-child td { border-top: 0; }
    th { font: 600 12.5px ui-monospace, "SF Mono", Menlo, monospace; white-space: nowrap; }
    td.type { color: var(--muted); font-size: 12px; white-space: nowrap; }
    td code { word-break: break-word; }
    .dataframe .scroll { overflow-x: auto; }
    .dataframe table { width: auto; font: 12px/1.4 ui-monospace, "SF Mono", Menlo, monospace; }
    .dataframe th, .dataframe td { white-space: nowrap; padding: 3px 10px; }
    .dataframe tr:first-child th { border-bottom: 1px solid var(--line); }
    .dataframe th.index { color: var(--muted); font-weight: 400; }
    .dataframe td.num { text-align: right; font-variant-numeric: tabular-nums; }
    .dataframe .more { margin: 8px 0 0; color: var(--muted); font-size: 12px; }
    .empty { color: var(--muted); text-align: center; margin-top: 30vh; }
    """
}

/// Lit plotly.min.js une seule fois (cache en mémoire, par chemin).
enum PlotlyLibrary {
    private static let cache = Mutex<[String: String]>([:])

    static func script(at path: String) -> String? {
        guard !path.isEmpty else { return nil }
        if let cached = cache.withLock({ $0[path] }) { return cached }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let safe = text.replacingOccurrences(of: "</script", with: "<\\/script")
        cache.withLock { $0[path] = safe }
        return safe
    }
}
