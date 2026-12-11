public import SwiftUI
public import AppKit
public import WebKit
import Core

/// Vue WebKit de l'aperçu.
///
/// - Le contenu s'exécute dans le **processus WebContent** de WebKit, séparé et
///   sandboxé : une boucle infinie ou un plantage JS ne bloque jamais l'app ;
///   si ce processus meurt, l'aperçu est rechargé automatiquement.
/// - Mise à jour à chaud : si les scripts n'ont pas changé, le DOM est « morphé »
///   (état des champs et défilement conservés). Sinon rechargement complet, avec
///   fondu depuis une capture de l'ancien rendu pour éviter tout clignotement.
/// - L'inspecteur web de Safari est disponible (clic droit → Inspecter l'élément).
public struct PreviewWebView: NSViewRepresentable {
    let session: PreviewSession
    let pageZoom: Double

    public init(session: PreviewSession, pageZoom: Double) {
        self.session = session
        self.pageZoom = pageZoom
    }

    public func makeCoordinator() -> PreviewWebController {
        PreviewWebController(session: session)
    }

    public func makeNSView(context: Context) -> PreviewContainerView {
        context.coordinator.container
    }

    public func updateNSView(_ view: PreviewContainerView, context: Context) {
        let controller = context.coordinator
        controller.setPageZoom(pageZoom)
        controller.setLinkMode(session.linkMode)
        if let document = session.document { controller.display(document) }
        if let request = session.highlightRequest { controller.highlight(request) }
    }

    public static func dismantleNSView(_ view: PreviewContainerView, coordinator: PreviewWebController) {
        coordinator.tearDown()
    }
}

/// Conteneur : la page web, et par-dessus une capture utilisée pour les fondus.
public final class PreviewContainerView: NSView {
    let webView: WKWebView
    private let snapshotView = NSImageView()

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        snapshotView.imageScaling = .scaleAxesIndependently
        snapshotView.translatesAutoresizingMaskIntoConstraints = false
        snapshotView.isHidden = true
        snapshotView.wantsLayer = true
        addSubview(snapshotView)
        for view in [webView, snapshotView] {
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor),
                view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) indisponible") }

    func showSnapshot(_ image: NSImage) {
        snapshotView.image = image
        snapshotView.alphaValue = 1
        snapshotView.isHidden = false
    }

    func fadeOutSnapshot() {
        guard !snapshotView.isHidden else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.18
            snapshotView.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.snapshotView.isHidden = true
                self?.snapshotView.image = nil
            }
        }
    }
}

/// Pilote le `WKWebView` : chargements, morphing, messages JS ↔ app.
@MainActor
public final class PreviewWebController: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let container: PreviewContainerView
    private let session: PreviewSession
    private var webView: WKWebView { container.webView }

    private var shownRevision: Int?
    private var loadedSignature: String?
    private var loadedKind: PreviewDocument.Kind?
    private var lastDocument: PreviewDocument?
    private var isLoading = false
    private var queued: PreviewDocument?
    private var pendingScroll: [Double]?
    private var lastHighlightID: UUID?
    private var linkMode = false

    init(session: PreviewSession) {
        self.session = session
        let configuration = WKWebViewConfiguration()
        let controller = WKUserContentController()
        configuration.userContentController = controller
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = true
        webView.allowsMagnification = false
        webView.underPageBackgroundColor = .white
        container = PreviewContainerView(webView: webView)
        super.init()

        if let url = Bundle.module.url(forResource: "PreviewBridge", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        } else {
            Log.app.error("PreviewBridge.js introuvable : lien code ↔ aperçu indisponible")
        }
        controller.add(WeakScriptMessageHandler(self), name: "bc")
        webView.navigationDelegate = self
    }

    func tearDown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "bc")
        webView.navigationDelegate = nil
    }

    // MARK: Affichage

    func display(_ document: PreviewDocument) {
        guard document.revision != shownRevision else { return }
        shownRevision = document.revision
        if isLoading {
            queued = document          // le plus récent remplacera l'éventuel précédent
            return
        }
        // Une page servie par le serveur de développement est toujours rechargée
        // (pas de morphing : le contenu vient du réseau local).
        if document.kind == .url || loadedKind == .url {
            isLoading = true
            Task { await fullLoad(document) }
        } else if loadedKind == document.kind, loadedSignature == document.scriptSignature {
            morph(to: document)
        } else {
            isLoading = true
            Task { await fullLoad(document) }
        }
    }

    private func morph(to document: PreviewDocument) {
        lastDocument = document
        Task {
            let script = "window.__bc ? window.__bc.update(\(Self.jsString(document.html))) : 'missing'"
            let result = try? await webView.evaluateJavaScript(script) as? String
            if result != "ok" {
                Log.app.debug("Morphing impossible (\(result ?? "nil")) : rechargement complet")
                isLoading = true
                await fullLoad(document)
            }
        }
    }

    private func fullLoad(_ document: PreviewDocument) async {
        isLoading = true
        lastDocument = document
        if loadedKind != nil {
            pendingScroll = try? await webView.evaluateJavaScript("[window.scrollX, window.scrollY]") as? [Double]
            if let image = try? await webView.takeSnapshot(configuration: nil) {
                container.showSnapshot(image)
            }
        }
        if document.kind == .web { session.clearConsole() }
        loadedKind = document.kind
        if document.kind == .url {
            loadedSignature = document.url?.absoluteString
            if let url = document.url {
                webView.load(URLRequest(url: url))
            }
            return
        }
        loadedSignature = document.scriptSignature
        webView.loadHTMLString(document.html, baseURL: document.baseURL)
    }

    private func finishLoad() {
        isLoading = false
        if let scroll = pendingScroll, scroll.count == 2 {
            webView.evaluateJavaScript("window.scrollTo(\(scroll[0]), \(scroll[1]))")
        }
        pendingScroll = nil
        webView.evaluateJavaScript("window.__bc && window.__bc.setLinkMode(\(linkMode))")
        Task {
            try? await Task.sleep(for: .milliseconds(40))
            container.fadeOutSnapshot()
        }
        if let next = queued {
            queued = nil
            shownRevision = nil
            display(next)
        }
    }

    func setPageZoom(_ zoom: Double) {
        if abs(webView.pageZoom - zoom) > 0.001 { webView.pageZoom = zoom }
    }

    func setLinkMode(_ enabled: Bool) {
        guard enabled != linkMode else { return }
        linkMode = enabled
        webView.evaluateJavaScript("window.__bc && window.__bc.setLinkMode(\(enabled))")
    }

    func highlight(_ request: LineHighlightRequest) {
        guard request.id != lastHighlightID else { return }
        lastHighlightID = request.id
        webView.evaluateJavaScript("window.__bc && window.__bc.highlightLine(\(request.line))")
    }

    // MARK: WKNavigationDelegate

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finishLoad()
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finishLoad()
    }

    /// Les liens cliqués dans l'aperçu ne quittent pas le document de l'utilisateur.
    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let isUserLink = navigationAction.navigationType == .linkActivated
        let url = navigationAction.request.url
        if isUserLink, let url, url.fragment != nil, url.path == webView.url?.path {
            decisionHandler(.allow)      // ancre interne (#section)
        } else if isUserLink {
            decisionHandler(.cancel)
            session.appendConsole(PreviewConsoleEntry(level: .info, text: "→ \(url?.absoluteString ?? "")"))
        } else {
            decisionHandler(.allow)
        }
    }

    /// Le processus WebContent a planté (boucle infinie tuée, mémoire…) : on recharge.
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoading = false
        loadedKind = nil
        session.reportRendererCrash()
        if let document = lastDocument {
            Task { await fullLoad(document) }
        }
    }

    // MARK: WKScriptMessageHandler

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "console":
            let level = PreviewConsoleEntry.Level(rawValue: body["level"] as? String ?? "log") ?? .log
            session.appendConsole(PreviewConsoleEntry(level: level, text: body["text"] as? String ?? ""))
        case "error":
            let line = (body["line"] as? Int).flatMap { $0 > 0 ? $0 : nil }
            session.appendConsole(PreviewConsoleEntry(level: .error, text: body["message"] as? String ?? "", line: line))
        case "select":
            if let line = body["line"] as? Int, line > 0 { session.onSelectLine?(line) }
        default:
            break
        }
    }

    /// Chaîne JavaScript littérale sûre (via JSON).
    static func jsString(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }
}

/// Évite le cycle de rétention WKUserContentController → gestionnaire.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
