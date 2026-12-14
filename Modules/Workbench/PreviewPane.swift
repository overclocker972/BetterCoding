public import SwiftUI
import DesignSystem
import SettingsStore
import LivePreview

/// Grand panneau d'aperçu en direct.
///
/// Contour en Liquid Glass (laisse voir le fond d'écran), contenu affiché fidèlement
/// sur un fond opaque : le fond animé ne traverse jamais le rendu.
struct PreviewPane: View {
    /// `true` dans la fenêtre séparée.
    var isDetachedWindow = false

    @Environment(PreviewSession.self) private var preview
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 6) {
            PreviewToolbar(isDetachedWindow: isDetachedWindow) {
                if isDetachedWindow {
                    dismissWindow(id: WindowID.preview)
                } else {
                    preview.isDetached = true
                    openWindow(id: WindowID.preview)
                }
            }
            Group {
                if preview.isDetached && !isDetachedWindow {
                    DetachedPlaceholder()
                } else if !settings.values.livePreviewEnabled {
                    PreviewMessage(systemImage: "eye.slash", title: Text(l: "preview.disabled"))
                } else {
                    PreviewCanvas()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(6)
        .glassPanel()
    }
}

enum WindowID {
    static let preview = "preview"
}

// MARK: - Barre d'outils de l'aperçu

private struct PreviewToolbar: View {
    let isDetachedWindow: Bool
    let toggleDetach: () -> Void
    @Environment(PreviewSession.self) private var preview
    @Environment(LiveCoordinator.self) private var live

    var body: some View {
        @Bindable var preview = preview
        HStack(spacing: 6) {
            Image(systemName: "eye").foregroundStyle(.secondary)
            Text(l: "preview.title").font(.headline)
            statusView
            Spacer(minLength: 4)

            Menu {
                Picker(selection: $preview.device) {
                    ForEach(LivePreview.PreviewDevice.allCases) { device in
                        Label { deviceName(device) } icon: { Image(systemName: device.systemImage) }.tag(device)
                    }
                } label: { EmptyView() }
                .pickerStyle(.inline)
                if preview.device == .custom {
                    Divider()
                    Button { preview.customSize = CGSize(width: 1280, height: 800) } label: { Text(verbatim: "1280 × 800") }
                    Button { preview.customSize = CGSize(width: 1024, height: 768) } label: { Text(verbatim: "1024 × 768") }
                    Button { preview.customSize = CGSize(width: 375, height: 667) } label: { Text(verbatim: "375 × 667") }
                }
            } label: {
                Image(systemName: preview.device.systemImage)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("preview.device"))

            Button { preview.landscape.toggle() } label: {
                Image(systemName: "rectangle.portrait.rotate")
            }
            .disabled(preview.deviceSize == nil)
            .help(L("preview.rotate"))

            Menu {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                    Button { preview.zoom = value } label: { Text(verbatim: "\(Int(value * 100)) %") }
                }
            } label: {
                Text(verbatim: "\(Int(preview.zoom * 100)) %").monospacedDigit()
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("preview.zoom"))

            Toggle(isOn: $preview.linkMode) { Image(systemName: "cursorarrow.rays") }
                .toggleStyle(.button)
                .help(L("preview.linkMode"))

            Button { live.runManually() } label: { Image(systemName: "arrow.clockwise") }
                .help(L("preview.refresh"))

            Button {
                Task { await live.toggleDevServer() }
            } label: {
                Image(systemName: live.isDevServerRunning ? "stop.circle.fill" : "network")
            }
            .help(live.isDevServerRunning ? L("preview.devServer.stop") : L("preview.devServer.start"))
            .disabled(live.pythonUnavailable)

            Button {
                Task { await live.toggleWebApp() }
            } label: {
                Image(systemName: live.isWebAppRunning ? "stop.circle" : "play.rectangle")
            }
            .help(live.isWebAppRunning ? L("preview.webApp.stop") : L("preview.webApp.start"))
            .disabled(live.pythonUnavailable)

            Button(action: toggleDetach) {
                Image(systemName: isDetachedWindow ? "rectangle.inset.filled.and.person.filled" : "macwindow.on.rectangle")
            }
            .help(isDetachedWindow ? L("preview.attach") : L("preview.detach"))
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .frame(height: 34)
    }

    @ViewBuilder
    private var statusView: some View {
        if live.isRunning || preview.status == .rendering {
            ProgressView().controlSize(.small)
        }
    }

    private func deviceName(_ device: LivePreview.PreviewDevice) -> Text {
        switch device {
        case .responsive: Text(l: "preview.device.responsive")
        case .desktop: Text(l: "preview.device.desktop")
        case .tablet: Text(l: "preview.device.tablet")
        case .mobile: Text(l: "preview.device.mobile")
        case .custom: Text(l: "preview.device.custom")
        }
    }
}

// MARK: - Zone de rendu

private struct PreviewCanvas: View {
    @Environment(PreviewSession.self) private var preview
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(LayoutStore.self) private var layout
    @Environment(LiveCoordinator.self) private var live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let viewport = PreviewViewport.fit(
                device: preview.deviceSize,
                landscape: preview.landscape,
                zoom: preview.zoom,
                in: geometry.size
            )
            ZStack {
                Palette.editorBackground

                if let frame = live.gameFrame {
                    GameView(frame: frame, isRunning: live.isGameRunning) { live.sendGameInput($0) }
                } else if let kind = live.nativeWindowKind {
                    NativeWindowHost(
                        kind: kind, isRunning: live.isGameRunning, processID: live.nativeWindowPID,
                        isCompiling: live.isSwiftUICompiling, previews: live.swiftUIPreviewNames,
                        selection: live.swiftUIPreviewIndex, onSelect: { live.selectSwiftUIPreview($0) }
                    ) { rect, visible in
                        live.placeNativeWindow(rect, visible: visible)
                    }
                } else if preview.document != nil {
                    ScrollView([.horizontal, .vertical]) {
                        PreviewWebView(session: preview, pageZoom: viewport.pageZoom)
                            .frame(width: viewport.frame.width, height: viewport.frame.height)
                            .clipShape(RoundedRectangle(cornerRadius: preview.deviceSize == nil ? 0 : 10, style: .continuous))
                            .shadow(color: .black.opacity(preview.deviceSize == nil ? 0 : 0.3), radius: 12, y: 4)
                            .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
                    }
                    .scrollDisabled(viewport.frame.width <= geometry.size.width && viewport.frame.height <= geometry.size.height)
                } else if workspace.selected?.language ?? .other == .other {
                    PreviewMessage(systemImage: "doc.questionmark", title: Text(l: "preview.unsupported"))
                } else {
                    PreviewMessage(systemImage: "sparkles.tv", title: Text(l: "preview.empty"))
                }

                if let issue = preview.issue {
                    if issue.keepsLastRender {
                        Color.black.opacity(0.28).allowsHitTesting(false).transition(.opacity)
                    }
                    VStack {
                        IssueBadge(issue: issue) {
                            if let line = issue.line { workspace.reveal(line: line) }
                        }
                        .padding(.top, 10)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if preview.errorCount > 0 {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button {
                                layout.layout.showBottomPanel = true
                                layout.layout.bottomTab = .previewConsole
                            } label: {
                                Label { Text(l: "preview.jsErrors \(preview.errorCount)") } icon: {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(.red.opacity(0.9)))
                                .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                            .padding(10)
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: preview.issue)
        }
    }
}

private struct IssueBadge: View {
    let issue: PreviewSession.Issue
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.octagon.fill")
                Text(verbatim: issue.message).lineLimit(2)
                if issue.keepsLastRender {
                    Text(l: "preview.lastValid").foregroundStyle(.white.opacity(0.75))
                }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color(red: 0.85, green: 0.16, blue: 0.2)))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .help(L("preview.issue.help"))
    }
}

private struct DetachedPlaceholder: View {
    @Environment(PreviewSession.self) private var preview
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        ZStack {
            Palette.editorBackground
            ContentUnavailableView {
                Label { Text(l: "preview.detached") } icon: { Image(systemName: "macwindow.on.rectangle") }
            } actions: {
                Button { dismissWindow(id: WindowID.preview) } label: { Text(l: "preview.attach") }
                    .adaptiveGlassButtonStyle()
            }
        }
    }
}

struct PreviewMessage: View {
    let systemImage: String
    let title: Text

    var body: some View {
        ZStack {
            Palette.editorBackground
            ContentUnavailableView { Label { title } icon: { Image(systemName: systemImage) } }
        }
    }
}

/// Contenu de la fenêtre d'aperçu détachée (pratique avec deux écrans).
public struct DetachedPreviewWindow: View {
    @Environment(PreviewSession.self) private var preview

    public init() {}

    public var body: some View {
        ZStack {
            WindowBackground()
            PreviewPane(isDetachedWindow: true).padding(10)
        }
        .frame(minWidth: 480, minHeight: 360)
        .onAppear { preview.isDetached = true }
        .onDisappear { preview.isDetached = false }
    }
}
