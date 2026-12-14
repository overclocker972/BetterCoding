import AppKit
import SwiftUI
import DesignSystem
import Execution

/// Emplacement d'une fenêtre tkinter ou Qt : le vrai programme ouvre sa fenêtre, posée
/// exactement sur le panneau d'aperçu et déplacée avec lui. Cette vue affiche
/// seulement un fond et un petit message, et donne sa place à l'écran.
struct NativeWindowHost: View {
    let kind: InteractiveKind
    let isRunning: Bool
    let processID: pid_t?
    var isCompiling = false
    /// `#Preview` du fichier SwiftUI (nil = sans nom) : un sélecteur s'affiche s'il y en a plusieurs.
    var previews: [String?] = []
    var selection = 0
    var onSelect: (Int) -> Void = { _ in }
    let place: (CGRect?, Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if kind == .swiftui {
                swiftUIBar
                Divider()
            }
            window
        }
    }

    /// Barre au-dessus de la fenêtre (jamais recouverte par elle) : choix du #Preview
    /// et indicateur de compilation pendant que l'ancienne vue reste affichée.
    private var swiftUIBar: some View {
        HStack(spacing: 8) {
            if previews.count > 1 {
                Picker(selection: Binding(get: { selection }, set: { onSelect($0) })) {
                    ForEach(previews.indices, id: \.self) { index in
                        if let name = previews[index] {
                            Text(verbatim: name).tag(index)
                        } else {
                            Text(l: "preview.swiftui.unnamed \(index + 1)").tag(index)
                        }
                    }
                } label: {
                    Text(l: "preview.swiftui.choose")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            } else {
                Label { Text(l: "preview.swiftui.label") } icon: { Image(systemName: "swift") }
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if isCompiling && processID != nil {
                ProgressView().controlSize(.small)
                Text(l: "preview.swiftui.updating").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    private var window: some View {
        ZStack(alignment: .bottom) {
            Palette.editorBackground
            NativeWindowAnchor(processID: processID, place: place)
                .accessibilityLabel(Text(l: labelKey))
            Group {
                if isRunning {
                    if kind == .swiftui && processID == nil {
                        Label { Text(l: "preview.swiftui.compiling") } icon: { ProgressView().controlSize(.small) }
                    } else {
                        Label { Text(l: hintKey) } icon: { Image(systemName: "macwindow") }
                    }
                } else {
                    Label { Text(l: "preview.tk.ended") } icon: { Image(systemName: "stop.circle") }
                }
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.bottom, 12)
            .allowsHitTesting(false)
        }
    }

    private var labelKey: LocalizedStringKey {
        switch kind {
        case .qt: "preview.qt.label"
        case .swiftui: "preview.swiftui.label"
        default: "preview.tk.label"
        }
    }

    private var hintKey: LocalizedStringKey {
        switch kind {
        case .qt: "preview.qt.hint"
        case .swiftui: "preview.swiftui.hint"
        default: "preview.tk.hint"
        }
    }
}

private struct NativeWindowAnchor: NSViewRepresentable {
    let processID: pid_t?
    let place: (CGRect?, Bool) -> Void

    func makeNSView(context: Context) -> NativeAnchorView {
        let view = NativeAnchorView()
        view.processID = processID
        view.place = place
        return view
    }

    func updateNSView(_ view: NativeAnchorView, context: Context) {
        view.processID = processID
        view.place = place
        view.refresh()
    }

    static func dismantleNSView(_ view: NativeAnchorView, coordinator: ()) {
        view.stop()
    }
}

/// Calcule la place de la vue à l'écran (points, origine en haut à gauche de l'écran
/// principal, comme Tk) et décide si la fenêtre tkinter doit se montrer.
final class NativeAnchorView: NSView {
    var processID: pid_t?
    var place: (CGRect?, Bool) -> Void = { _, _ in }
    private var observers: [any NSObjectProtocol] = []
    private var timer: Timer?
    private var lastRect: CGRect?
    private var lastVisible: Bool?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()
        guard let window else {
            send(nil, false)
            return
        }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didMoveNotification, NSWindow.didResizeNotification,
            NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification,
            NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        // Filet de sécurité : animations de mise en page que rien ne signale.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    override func layout() {
        super.layout()
        refresh()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refresh()
    }

    func stop() {
        removeObservers()
        send(nil, false)
    }

    func refresh() {
        guard let window, let screen = NSScreen.screens.first else {
            send(nil, false)
            return
        }
        let inWindow = convert(bounds, to: nil)
        let onScreen = window.convertToScreen(inWindow)
        let rect = CGRect(
            x: onScreen.minX.rounded(),
            y: (screen.frame.maxY - onScreen.maxY).rounded(),
            width: onScreen.width.rounded(),
            height: onScreen.height.rounded()
        )
        send(rect.width >= 20 && rect.height >= 20 ? rect : nil, isShown(in: window))
    }

    private func isShown(in window: NSWindow) -> Bool {
        guard window.isVisible, !window.isMiniaturized,
              window.occlusionState.contains(.visible),
              window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor
        else { return false }
        if NSApp.isActive { return window.isMainWindow }
        // La fenêtre tkinter elle-même a le clavier : on reste affiché.
        if let processID, NSWorkspace.shared.frontmostApplication?.processIdentifier == processID {
            return true
        }
        return false
    }

    private func send(_ rect: CGRect?, _ visible: Bool) {
        let shown = visible && rect != nil
        guard rect != lastRect || shown != lastVisible else { return }
        if rect != nil { lastRect = rect }
        lastVisible = shown
        place(rect, shown)
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers = []
        timer?.invalidate()
        timer = nil
    }
}
