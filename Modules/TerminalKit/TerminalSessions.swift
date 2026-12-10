public import SwiftUI
public import Observation
public import SwiftTerm
import AppKit

/// Un onglet de terminal : un vrai shell (zsh de l'utilisateur) dans un pseudo-terminal.
@MainActor
@Observable
public final class TerminalTab: Identifiable {
    public let id = UUID()
    public internal(set) var title: String
    public internal(set) var isRunning = true
    @ObservationIgnored let view: LocalProcessTerminalView
    @ObservationIgnored private var delegate: TabDelegate?

    init(index: Int, directory: URL) {
        title = "zsh \(index)"
        view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.086, green: 0.086, blue: 0.106, alpha: 1)
                : NSColor(srgbRed: 0.984, green: 0.984, blue: 0.992, alpha: 1)
        }
        view.nativeForegroundColor = .labelColor
        let delegate = TabDelegate(tab: self)
        self.delegate = delegate
        view.processDelegate = delegate

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "BetterCoding"
        view.startProcess(
            executable: shell,
            args: ["-l"],
            environment: environment.map { "\($0.key)=\($0.value)" },
            execName: "-" + (shell as NSString).lastPathComponent,
            currentDirectory: directory.path
        )
    }

    func terminate() {
        if isRunning { view.terminate() }
    }
}

/// Reçoit les notifications du terminal (titre, fin du shell…).
@MainActor
private final class TabDelegate: LocalProcessTerminalViewDelegate {
    weak var tab: TerminalTab?
    init(tab: TerminalTab) { self.tab = tab }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        if !title.isEmpty { tab?.title = title }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        tab?.isRunning = false
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        tab?.isRunning = false
        tab?.title = "⚠︎ \(error)"
    }
}

/// Onglets de terminal du panneau du bas. Les shells survivent aux changements d'onglet.
@MainActor
@Observable
public final class TerminalSessions {
    public private(set) var tabs: [TerminalTab] = []
    public var selectedID: TerminalTab.ID?
    public var directory: URL
    private var counter = 0

    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.directory = directory
    }

    public var selected: TerminalTab? {
        tabs.first { $0.id == selectedID } ?? tabs.first
    }

    /// Ouvre un nouvel onglet (shell de connexion dans le dossier courant).
    @discardableResult
    public func newTab() -> TerminalTab {
        counter += 1
        let tab = TerminalTab(index: counter, directory: directory)
        tabs.append(tab)
        selectedID = tab.id
        return tab
    }

    public func close(_ tab: TerminalTab) {
        tab.terminate()
        tabs.removeAll { $0.id == tab.id }
        if selectedID == tab.id { selectedID = tabs.last?.id }
    }

    /// Crée un premier onglet si aucun n'existe (ouverture paresseuse du shell).
    public func ensureOneTab() {
        if tabs.isEmpty { newTab() }
    }
}

/// Affiche le terminal de l'onglet sélectionné.
public struct TerminalHostView: NSViewRepresentable {
    let tab: TerminalTab

    public init(tab: TerminalTab) {
        self.tab = tab
    }

    public func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(tab.view, to: container)
        return container
    }

    public func updateNSView(_ container: NSView, context: Context) {
        guard container.subviews.first !== tab.view else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        attach(tab.view, to: container)
    }

    private func attach(_ view: NSView, to container: NSView) {
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    }
}
