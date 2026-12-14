import AppKit
import Foundation
import Observation
import Execution
import LivePreview
import SettingsStore

/// Problème affiché dans l'onglet « Problèmes ».
struct Problem: Identifiable, Equatable {
    enum Severity { case error, warning }
    let id = UUID()
    var severity: Severity
    var message: String
    var line: Int?
}

/// Demande de confirmation avant une exécution hors mode sûr.
struct UnsafeRunRequest: Identifiable {
    let id = UUID()
    let actions: [String]
}

/// Orchestration du mode Live et de l'exécution manuelle.
///
/// - debounce partagé par l'exécution et l'aperçu (réglage « Délai après la dernière frappe ») ;
/// - chaque frappe annule la tâche en cours, ce qui tue le processus Python précédent ;
/// - erreur de syntaxe : le dernier résultat valide reste affiché (grisé / voilé) ;
/// - en Live, le mode sûr bloque fichiers, réseau et sous-processus ; ⌘R propose
///   de relancer sans le mode sûr, après confirmation.
@MainActor
@Observable
final class LiveCoordinator {
    enum Trigger { case live, manual }

    private(set) var isRunning = false
    /// Vrai tant qu'un serveur de développement local alimente l'aperçu.
    private(set) var isDevServerRunning = false
    /// Vrai tant qu'une application web Python (Flask/Streamlit/…) est lancée.
    private(set) var isWebAppRunning = false
    /// Dernier résultat Python dont le code était syntaxiquement valide.
    private(set) var output: PythonRunOutput?
    /// `true` si le code actuel est invalide : `output` est l'ancien résultat (grisé).
    private(set) var outputIsStale = false
    private(set) var problems: [Problem] = []
    /// Valeurs en bout de ligne du dernier rendu Python valide, avec le code qui les a produites.
    private(set) var inlineValues: InlineValueSet?
    var unsafeRunRequest: UnsafeRunRequest?
    /// Message affiché quand aucun interpréteur Python n'est trouvé.
    private(set) var pythonUnavailable = false
    /// Dernière image du jeu pygame affiché dans l'aperçu.
    private(set) var gameFrame: GameFrame?
    /// Vrai tant que le jeu pygame ou la fenêtre tkinter tourne.
    private(set) var isGameRunning = false
    /// Fenêtre tkinter posée sur l'aperçu (reste réglé après la fin du programme,
    /// jusqu'à la sortie de ce mode).
    private(set) var nativeWindowKind: InteractiveKind?
    /// Processus Python de la fenêtre tkinter, pour savoir s'il est au premier plan.
    private(set) var nativeWindowPID: pid_t?
    /// Noms des `#Preview` du fichier SwiftUI (nil = sans nom) et aperçu choisi.
    private(set) var swiftUIPreviewNames: [String?] = []
    private(set) var swiftUIPreviewIndex = 0
    /// Une nouvelle version de la vue SwiftUI compile pendant que l'ancienne reste affichée.
    private(set) var isSwiftUICompiling = false

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let workspace: WorkspaceSession
    @ObservationIgnored private let preview: PreviewSession
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let runner: PythonRunner?
    @ObservationIgnored private let codeRunner = CodeRunner()
    @ObservationIgnored private var devServerProcess: Process?
    /// Dossiers de paquets pip (venv du projet, paquets de l'app), fournis par `AppModel`.
    @ObservationIgnored var extraPythonPaths: @MainActor () -> [URL] = { [] }
    @ObservationIgnored private var webAppProcess: Process?
    @ObservationIgnored private var gameSession: PythonInteractiveSession?
    @ObservationIgnored private var gameGeneration = 0
    /// Dernière place connue du panneau d'aperçu, renvoyée à chaque nouvelle fenêtre tkinter.
    @ObservationIgnored private var windowPlacement: CGRect?
    @ObservationIgnored private var windowVisible = false
    private var webAppURLFound = false
    /// Aperçu SwiftUI : session affichée, et session qui compile en attendant de la remplacer.
    @ObservationIgnored private var swiftUIShown: SwiftUIRun?
    @ObservationIgnored private var swiftUIPending: SwiftUIRun?
    @ObservationIgnored private var swiftUIKey: String?
    @ObservationIgnored private var swiftUIDocumentID: UUID?

    private struct SwiftUIRun {
        let id: UUID
        let session: PythonInteractiveSession
        let task: Task<Void, Never>
    }

    init(settings: AppSettings, workspace: WorkspaceSession, preview: PreviewSession) {
        self.settings = settings
        self.workspace = workspace
        self.preview = preview
        // Réserve de processus chauds : numpy/matplotlib déjà importés à chaque rendu Live.
        runner = PythonLocator.defaultInterpreter().map { PythonRunner(interpreter: $0, warmPool: WarmPool()) }
        pythonUnavailable = runner == nil
        if settings.values.liveModeEnabled {
            runner?.prewarm(safeMode: settings.values.safeModeEnabled)
        }
    }

    // MARK: Déclencheurs

    /// Le texte du document actif a changé.
    func textDidChange() {
        guard settings.values.liveModeEnabled else { return }
        schedule(after: .milliseconds(settings.values.liveDebounceMilliseconds))
    }

    /// Changement de document, de mode ou réglage : rendu immédiat en Live.
    func refresh() {
        guard settings.values.liveModeEnabled else { return }
        schedule(after: .zero)
    }

    /// ⌘R / bouton Exécuter.
    func runManually(safeMode: Bool = true) {
        task?.cancel()
        task = Task { await render(.manual, safeMode: safeMode) }
    }

    /// Bouton Arrêter : annule la tâche, ce qui tue le processus.
    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
        endGame()
        preview.markReady()
    }

    /// Arrête le jeu pygame ou la fenêtre tkinter en cours et nettoie l'aperçu.
    private func endGame() {
        gameSession?.send(.quit)
        for run in [swiftUIPending, swiftUIShown].compactMap({ $0 }) {
            run.session.send(.quit)
            run.task.cancel()
        }
        swiftUIPending = nil
        swiftUIShown = nil
        swiftUIKey = nil
        isSwiftUICompiling = false
        gameSession = nil
        gameGeneration += 1
        isGameRunning = false
        gameFrame = nil
        nativeWindowKind = nil
        nativeWindowPID = nil
    }

    /// Place du panneau d'aperçu à l'écran (points, origine en haut à gauche de l'écran
    /// principal) et visibilité : la fenêtre tkinter suit le panneau.
    func placeNativeWindow(_ rect: CGRect?, visible: Bool) {
        if let rect, rect != windowPlacement {
            windowPlacement = rect
            gameSession?.send(.place(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
            swiftUIPending?.session.send(.place(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
        }
        let shown = visible && rect != nil
        if shown != windowVisible {
            windowVisible = shown
            gameSession?.send(.visibility(shown))
            swiftUIPending?.session.send(.visibility(shown))
        }
    }

    /// Choisit le `#Preview` à afficher quand le fichier en a plusieurs.
    func selectSwiftUIPreview(_ index: Int) {
        guard index != swiftUIPreviewIndex, swiftUIPreviewNames.indices.contains(index) else { return }
        swiftUIPreviewIndex = index
        if settings.values.liveModeEnabled { schedule(after: .zero) } else { runManually() }
    }

    /// Transmet une touche ou un geste de souris au jeu en cours.
    func sendGameInput(_ input: InteractiveInput) {
        guard isGameRunning, let gameSession else { return }
        gameSession.send(input)
    }

    /// Un programme pygame est joué dans l'aperçu au lieu d'être exécuté jusqu'au bout.
    nonisolated static func usesPygame(_ source: String) -> Bool {
        source.range(of: #"(?m)^\s*(import\s+pygame\b|from\s+pygame\b)"#, options: .regularExpression) != nil
    }

    /// Une interface tkinter s'ouvre en vraie fenêtre posée sur l'aperçu.
    nonisolated static func usesTkinter(_ source: String) -> Bool {
        source.range(of: #"(?m)^\s*(import\s+tkinter\b|from\s+tkinter\b)"#, options: .regularExpression) != nil
    }

    /// Une interface PyQt ou PySide s'ouvre, elle aussi, en vraie fenêtre posée sur l'aperçu.
    nonisolated static func usesQt(_ source: String) -> Bool {
        source.range(of: #"(?m)^\s*(import|from)\s+(PyQt[56]|PySide[26])\b"#, options: .regularExpression) != nil
    }

    /// Programme interactif à faire tourner dans l'aperçu, s'il y en a un.
    nonisolated static func interactiveKind(of source: String) -> InteractiveKind? {
        if usesPygame(source) { return .pygame }
        if usesQt(source) { return .qt }
        if usesTkinter(source) { return .tkinter }
        return nil
    }

    /// Programme interactif du document : jeu ou fenêtre Python, ou vue SwiftUI à prévisualiser.
    nonisolated static func interactiveKind(of document: EditorDocument) -> InteractiveKind? {
        switch document.language {
        case .python:
            return interactiveKind(of: document.text)
        case .other where CodeLanguage(fileName: document.name) == .swift:
            return SwiftUIPreviewSource.isPreviewable(document.text) ? .swiftui : nil
        default:
            return nil
        }
    }

    /// Confirmation donnée : relance sans le mode sûr.
    func confirmUnsafeRun() {
        unsafeRunRequest = nil
        runManually(safeMode: false)
    }

    /// Démarre ou arrête le serveur de développement embarqué, qui sert le dossier
    /// du projet et affiche son URL dans l'aperçu.
    func toggleDevServer() async {
        if devServerProcess != nil {
            stopDevServer()
            return
        }
        guard let interpreter = PythonLocator.defaultInterpreter() else {
            pythonUnavailable = true
            return
        }
        let directory = workspace.directory.path
        for port in 8000..<8100 {
            let process = Process()
            process.executableURL = interpreter
            process.arguments = ["-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory", directory]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { continue }
            try? await Task.sleep(for: .milliseconds(350))
            if process.isRunning {
                devServerProcess = process
                isDevServerRunning = true
                if let url = URL(string: "http://127.0.0.1:\(port)/") {
                    preview.show(PreviewDocument(kind: .url, url: url))
                }
                process.terminationHandler = { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.devServerProcess === process else { return }
                        self.devServerProcess = nil
                        self.isDevServerRunning = false
                    }
                }
                return
            } else {
                process.terminate()
            }
        }
        isDevServerRunning = false
    }

    /// Arrête le serveur de développement et revient au rendu normal du fichier.
    func stopDevServer() {
        devServerProcess?.terminate()
        devServerProcess = nil
        isDevServerRunning = false
        refresh()
    }

    @MainActor
    private func handleWebAppOutput(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return }
        let pattern = #"https?://(?:127\.0\.0\.1|localhost|0\.0\.0\.0)(?::\d+)?(?:/\S*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let urlRange = Range(match.range, in: text) else { return }
        // 0.0.0.0 signifie « toutes les interfaces » : on charge en local.
        let urlString = String(text[urlRange])
            .trimmingCharacters(in: CharacterSet(charactersIn: ")]>,.;"))
            .replacingOccurrences(of: "://0.0.0.0", with: "://127.0.0.1")
        guard !webAppURLFound, let url = URL(string: urlString) else { return }
        webAppURLFound = true
        preview.show(PreviewDocument(kind: .url, url: url))
    }

    /// Lance le fichier Python actif comme application (Flask, Streamlit, …) et,
    /// dès qu'une URL locale est détectée dans sa sortie, l'affiche dans l'aperçu.
    func toggleWebApp() async {
        if webAppProcess != nil {
            stopWebApp()
            return
        }
        guard let document = workspace.selected, document.language == .python else { return }
        guard let interpreter = PythonLocator.defaultInterpreter() else {
            pythonUnavailable = true
            return
        }
        let process = Process()
        process.executableURL = interpreter
        process.arguments = Self.webAppArguments(path: document.url.path, source: document.text)
        process.currentDirectoryURL = workspace.directory
        let packagePaths = extraPythonPaths().map(\.path)
        if !packagePaths.isEmpty {
            var environment = ProcessInfo.processInfo.environment
            let existing = environment["PYTHONPATH"].map { [$0] } ?? []
            environment["PYTHONPATH"] = (existing + packagePaths).joined(separator: ":")
            process.environment = environment
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        webAppURLFound = false
        isWebAppRunning = true

        for pipe in [outPipe, errPipe] {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                // Fin de flux : sans cela le gestionnaire serait rappelé en boucle.
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                Task { @MainActor in
                    self?.handleWebAppOutput(data)
                }
            }
        }

        do { try process.run() } catch {
            isWebAppRunning = false
            return
        }
        webAppProcess = process
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.webAppProcess === process else { return }
                self.webAppProcess = nil
                self.isWebAppRunning = false
            }
        }
    }

    /// Streamlit ne se lance pas avec `python fichier.py` mais avec `streamlit run`.
    nonisolated static func webAppArguments(path: String, source: String) -> [String] {
        let usesStreamlit = source.range(
            of: #"^\s*(import streamlit|from streamlit\b)"#,
            options: [.regularExpression, .anchored]
        ) != nil || source.contains("\nimport streamlit") || source.contains("\nfrom streamlit")
        if usesStreamlit {
            return ["-m", "streamlit", "run", path, "--server.headless", "true", "--browser.gatherUsageStats", "false"]
        }
        return [path]
    }

    func stopWebApp() {
        webAppProcess?.terminate()
        webAppProcess = nil
        isWebAppRunning = false
        refresh()
    }

    private func schedule(after delay: Duration) {
        task?.cancel()
        task = Task {
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            await render(.live, safeMode: settings.values.safeModeEnabled)
        }
    }

    // MARK: Rendu

    private func render(_ trigger: Trigger, safeMode: Bool) async {
        // En mode serveur de développement, l'aperçu est piloté par l'URL locale :
        // on ne l'écrase pas à chaque frappe.
        guard devServerProcess == nil else { return }
        guard let document = workspace.selected else {
            problems = []
            return
        }
        let interactive = Self.interactiveKind(of: document)
        updateSwiftUIPreviews(document, isSwiftUI: interactive == .swiftui)
        if gameFrame != nil || gameSession != nil || nativeWindowKind != nil {
            if interactive == nil || (nativeWindowKind != nil && interactive != nativeWindowKind) { endGame() }
        }
        let values = settings.values
        let updatesPreview = values.livePreviewEnabled && (trigger == .manual || values.previewUpdatesLive)

        switch document.language {
        case .html:
            problems = []
            guard updatesPreview else { return }
            let instrumented = HTMLInstrumenter.instrument(document.text)
            preview.show(PreviewDocument(
                kind: .web,
                html: instrumented.html,
                scriptSignature: instrumented.scriptSignature,
                baseURL: workspace.directory
            ))

        case .python:
            await runPython(document, trigger: trigger, safeMode: safeMode, updatesPreview: updatesPreview)

        case .notebook:
            // Les notebooks s'exécutent cellule par cellule (noyau du notebook), pas en direct.
            problems = []

        case .other:
            guard let language = CodeLanguage(fileName: document.name) else {
                problems = []
                return
            }
            if interactive == .swiftui {
                // Aperçu SwiftUI : recompilé après chaque pause de frappe (binaire en cache).
                guard trigger == .manual || updatesPreview else { return }
                startSwiftUIPreview(document, sandboxed: trigger == .live && safeMode, force: trigger == .manual)
                return
            }
            // En Live, seuls les langages rapides à lancer sont exécutés à chaque frappe.
            guard trigger == .manual || language.supportsLive else { return }
            await runCode(document, language: language, trigger: trigger, safeMode: safeMode)
        }
    }

    /// JavaScript, C, Swift, Go, Rust… : compilation éventuelle puis exécution,
    /// sortie dans la console et erreurs dans l'onglet Problèmes.
    private func runCode(_ document: EditorDocument, language: CodeLanguage, trigger: Trigger, safeMode: Bool) async {
        let timeout: Duration = trigger == .live
            ? .seconds(settings.values.liveTimeoutSeconds)
            : .seconds(max(settings.values.liveTimeoutSeconds, 60))
        let request = CodeRunRequest(
            code: document.text,
            fileName: document.name,
            language: language,
            sandboxed: trigger == .live && safeMode,
            timeout: timeout,
            workingDirectory: workspace.directory
        )

        isRunning = true
        var result = PythonRunOutput()
        for await event in codeRunner.run(request) {
            result.apply(event)
            if !result.isSyntaxInvalid, case .stdout = event { output = result; outputIsStale = false }
        }
        guard !Task.isCancelled else { return }
        isRunning = false
        problems = Self.problems(from: result)
        if result.isSyntaxInvalid {
            // Erreur de compilation : la console montre le message du compilateur.
            output = result
            outputIsStale = false
            return
        }
        output = result
        outputIsStale = false
        inlineValues = nil
    }

    private func runPython(_ document: EditorDocument, trigger: Trigger, safeMode: Bool, updatesPreview: Bool) async {
        guard let runner else {
            pythonUnavailable = true
            return
        }
        let timeout: Duration = trigger == .live
            ? .seconds(settings.values.liveTimeoutSeconds)
            : .seconds(max(settings.values.liveTimeoutSeconds, 60))
        let request = PythonRunRequest(
            code: document.text,
            fileName: document.name,
            safeMode: safeMode,
            timeout: timeout,
            workingDirectory: workspace.directory,
            extraPaths: extraPythonPaths()
        )

        if let interactive = Self.interactiveKind(of: document.text) {
            var gameRequest = request
            gameRequest.inlineValues = false
            await runGame(gameRequest, runner: runner, kind: interactive)
            return
        }
        isRunning = true
        if updatesPreview { preview.markRendering() }
        var result = PythonRunOutput()
        for await event in runner.run(request) {
            result.apply(event)
            // La console se remplit au fil de l'eau, sauf si le code est invalide.
            if !result.isSyntaxInvalid, case .stdout = event { output = result; outputIsStale = false }
        }
        guard !Task.isCancelled else { return }   // une frappe plus récente a pris le relais
        isRunning = false

        problems = Self.problems(from: result)

        if result.isSyntaxInvalid {
            outputIsStale = output != nil
            if updatesPreview {
                preview.markStale(message: Self.describe(result), line: result.failureLine)
            }
            return
        }

        output = result
        outputIsStale = false
        // Délai dépassé : le runtime n'a rien envoyé, on garde les anciennes valeurs (grisées).
        if result.exit != .timedOut {
            inlineValues = InlineValueSet(
                documentID: document.id,
                source: document.text,
                values: result.inlineValues,
                truncated: result.inlineValuesTruncated
            )
        }

        if updatesPreview {
            let producedVisual = result.turtleSVG != nil || !result.images.isEmpty
            if result.exit == .timedOut || (result.exception != nil && !producedVisual && preview.document != nil
                                            && preview.document?.kind == .report && result.stdout.isEmpty) {
                preview.markStale(message: Self.describe(result), line: result.failureLine)
            } else {
                preview.show(PythonReportRenderer.render(result, baseURL: workspace.directory))
                if result.failureSummary != nil {
                    preview.flag(message: Self.describe(result), line: result.failureLine)
                }
            }
        }

        if trigger == .manual, safeMode, !result.blockedActions.isEmpty {
            unsafeRunRequest = UnsafeRunRequest(actions: result.blockedActions)
        }
    }

    /// Jeu pygame ou fenêtre tkinter/Qt : le processus reste vivant (images et clavier pour
    /// pygame, place du panneau pour les fenêtres). Une nouvelle frappe annule la tâche, ce qui
    /// arrête le programme et le relance avec le nouveau code.
    private func runGame(_ request: PythonRunRequest, runner: PythonRunner, kind: InteractiveKind) async {
        gameSession?.send(.quit)
        await runInteractive(runner.interactive(request, kind: kind), kind: kind)
    }

    // MARK: Aperçu SwiftUI

    /// Liste des `#Preview` du document ; le choix revient au premier quand on change de fichier.
    private func updateSwiftUIPreviews(_ document: EditorDocument, isSwiftUI: Bool) {
        guard isSwiftUI else {
            if !swiftUIPreviewNames.isEmpty { swiftUIPreviewNames = [] }
            return
        }
        if swiftUIDocumentID != document.id {
            swiftUIDocumentID = document.id
            swiftUIPreviewIndex = 0
        }
        let names = SwiftUIPreviewSource.rewrite(document.text)?.previewNames ?? []
        if names != swiftUIPreviewNames { swiftUIPreviewNames = names }
        if swiftUIPreviewIndex >= max(names.count, 1) { swiftUIPreviewIndex = max(names.count - 1, 0) }
    }

    /// Lance la compilation de la vue sans bloquer : l'ancienne fenêtre reste affichée
    /// jusqu'à ce que la nouvelle soit prête, puis elle est fermée.
    private func startSwiftUIPreview(_ document: EditorDocument, sandboxed: Bool, force: Bool) {
        let index = swiftUIPreviewIndex
        let key = "\(sandboxed)|\(index)|\(document.name)|\(document.text)"
        if !force, key == swiftUIKey, swiftUIPending != nil || swiftUIShown != nil { return }
        swiftUIKey = key
        if let pending = swiftUIPending {
            pending.session.send(.quit)
            pending.task.cancel()
        }
        let session = SwiftUIPreviewRunner.session(
            source: document.text, fileName: document.name, selecting: index,
            workingDirectory: workspace.directory, sandboxed: sandboxed
        )
        if let rect = windowPlacement {
            session.send(.place(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
        }
        session.send(.visibility(windowVisible))
        if swiftUIShown == nil {
            gameSession?.send(.quit)
            gameSession = nil
            gameFrame = nil
            nativeWindowKind = .swiftui
            nativeWindowPID = nil
            isGameRunning = true
        }
        isRunning = true
        isSwiftUICompiling = true
        let id = UUID()
        let task = Task { [weak self] in _ = await self?.driveSwiftUI(session, id: id) }
        swiftUIPending = SwiftUIRun(id: id, session: session, task: task)
    }

    private func driveSwiftUI(_ session: PythonInteractiveSession, id: UUID) async {
        let watcher = Task { [weak self] in
            while !Task.isCancelled {
                if let pid = session.processID {
                    self?.promoteSwiftUI(id: id, pid: pid)
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        var result = PythonRunOutput()
        for await event in session.events {
            result.apply(event)
            if case .stdout = event, !result.isSyntaxInvalid, swiftUIShown?.id == id {
                output = result
                outputIsStale = false
            }
        }
        watcher.cancel()
        guard !Task.isCancelled else { return }
        finishSwiftUI(id: id, result: result)
    }

    /// La nouvelle fenêtre est ouverte : elle remplace l'ancienne.
    private func promoteSwiftUI(id: UUID, pid: pid_t) {
        guard let pending = swiftUIPending, pending.id == id else { return }
        swiftUIPending = nil
        if let old = swiftUIShown {
            old.session.send(.quit)
            old.task.cancel()
        }
        swiftUIShown = pending
        gameGeneration += 1
        gameSession = pending.session
        gameFrame = nil
        nativeWindowKind = .swiftui
        nativeWindowPID = pid
        isGameRunning = true
        isRunning = false
        isSwiftUICompiling = false
        problems = []
    }

    /// Fin d'une session : échec de compilation (l'ancienne fenêtre reste) ou fenêtre fermée.
    private func finishSwiftUI(id: UUID, result: PythonRunOutput) {
        if swiftUIPending?.id == id {
            swiftUIPending = nil
            isSwiftUICompiling = false
            if swiftUIShown == nil { isGameRunning = false }
        } else if swiftUIShown?.id == id {
            swiftUIShown = nil
            gameSession = nil
            gameGeneration += 1
            isGameRunning = false
            swiftUIKey = nil
        } else {
            return
        }
        isRunning = swiftUIPending != nil
        problems = Self.problems(from: result)
        output = result
        outputIsStale = false
        inlineValues = nil
    }

    /// Fait vivre une session interactive (Python ou SwiftUI) jusqu'à sa fin.
    private func runInteractive(_ session: PythonInteractiveSession, kind: InteractiveKind) async {
        gameSession?.send(.quit)
        gameGeneration += 1
        let generation = gameGeneration
        gameSession = session
        isGameRunning = true
        if kind.usesNativeWindow {
            gameFrame = nil
            nativeWindowKind = kind
            nativeWindowPID = session.processID
            if let rect = windowPlacement {
                session.send(.place(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
            }
            session.send(.visibility(windowVisible))
            if session.processID == nil {
                // SwiftUI : le processus n'existe qu'après la compilation.
                Task { [weak self] in
                    while let self, self.gameGeneration == generation, self.isGameRunning {
                        if let pid = session.processID {
                            self.nativeWindowPID = pid
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                }
            }
        } else {
            nativeWindowKind = nil
            nativeWindowPID = nil
        }
        isRunning = true
        var result = PythonRunOutput()
        for await event in session.events {
            if case .message(.frame(let frame)) = event {
                if let image = GameFrame(frame) { gameFrame = image }
                continue
            }
            result.apply(event)
            if case .stdout = event, !result.isSyntaxInvalid { output = result; outputIsStale = false }
        }
        guard !Task.isCancelled else { return }
        if gameGeneration == generation { gameSession = nil }
        isGameRunning = false
        isRunning = false
        problems = Self.problems(from: result)
        if result.isSyntaxInvalid {
            outputIsStale = output != nil
            return
        }
        output = result
        outputIsStale = false
        inlineValues = nil
    }

    private static func describe(_ result: PythonRunOutput) -> String {
        let summary = result.failureSummary ?? ""
        guard let line = result.failureLine else { return summary }
        return L("problems.line \(line)") + " — " + summary
    }

    private static func problems(from result: PythonRunOutput) -> [Problem] {
        var problems: [Problem] = []
        if let error = result.syntaxError {
            problems.append(Problem(severity: .error, message: L("problems.syntax \(error.message)"), line: error.line))
        }
        if let exception = result.exception {
            problems.append(Problem(severity: .error, message: "\(exception.name) : \(exception.message)", line: exception.line))
        }
        if result.syntaxError == nil, result.exception == nil, let summary = result.failureSummary {
            problems.append(Problem(severity: .error, message: summary, line: nil))
        }
        for action in result.blockedActions {
            problems.append(Problem(severity: .warning, message: L("problems.blocked \(action)"), line: nil))
        }
        return problems
    }
}

/// Image décodée d'un jeu pygame, avec sa taille en pixels du jeu.
struct GameFrame {
    let image: NSImage
    let width: Int
    let height: Int

    init?(_ frame: LiveFrame) {
        guard let data = Data(base64Encoded: frame.data), let image = NSImage(data: data) else { return nil }
        self.image = image
        width = max(1, frame.width)
        height = max(1, frame.height)
    }
}

/// Valeurs inline d'un document, liées au texte exact exécuté.
struct InlineValueSet: Equatable {
    var documentID: UUID
    /// Code exécuté : si le texte a changé depuis, les valeurs sont affichées atténuées.
    var source: String
    var values: [InlineValue]
    var truncated: Bool
}
