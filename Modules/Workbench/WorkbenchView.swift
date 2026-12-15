public import SwiftUI
import Core
import DesignSystem
import SettingsStore
import LivePreview
import AIEngine
import MusicControl

/// Fenêtre principale.
///
/// ┌ barre d'outils (verre) ──────────────────────────────────────────────┐
/// │ fichiers │ code (~37 %)   │ APERÇU EN DIRECT (~46 %)  │ IA (repliable) │
/// ├──────────┴────────────────┴───────────────────────────┴────────────────┤
/// │ Terminal · Sortie · Problèmes · Console de l'aperçu                     │
/// └─────────────────────────────────────────────────────────────────────────┘
/// Fenêtre étroite : l'IA passe en superposition, puis code et aperçu en onglets.
public struct WorkbenchView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LayoutStore.self) private var layoutStore
    @Environment(LiveCoordinator.self) private var live
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AIChatModel.self) private var chat
    @Environment(MusicPlayerModel.self) private var music
    @Environment(PaletteModel.self) private var palette
    @Environment(PackagesModel.self) private var packages
    @Environment(HistoryModel.self) private var history
    @Environment(SnapshotModel.self) private var snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewState private var windowWidth: Double = 1440
    @ViewState private var aiOverlayOpen = false
    @ViewState private var compactTab: CompactCenterTab = .code

    public init() {}

    public var body: some View {
        @Bindable var layoutStore = layoutStore
        let layout = layoutStore.layout
        let showPreview = layout.showPreview && settings.values.livePreviewEnabled
        let aiEnabled = settings.values.aiEnabled
        let aiInline = aiEnabled && layout.showAIPanel && windowWidth >= LayoutLimits.aiInlineMinimumWindowWidth
        let compact = windowWidth < LayoutLimits.splitMinimumWindowWidth && layout.showCode && showPreview

        ZStack {
            WindowBackground()

            GlassEffectContainer(spacing: 20) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if layout.showSidebar {
                            SidebarPanel()
                                .frame(width: layout.sidebarWidth)
                                .transition(.move(edge: .leading).combined(with: .opacity))
                            ResizeHandle(orientation: .vertical, value: $layoutStore.layout.sidebarWidth,
                                         range: LayoutLimits.sidebarWidth, direction: 1)
                        }

                        CenterArea(showCode: layout.showCode, showPreview: showPreview, compact: compact, compactTab: $compactTab)
                            // Mode focus : le code seul, centré, sur une largeur confortable à lire.
                            .frame(maxWidth: focusCodeWidth(layoutStore))
                            .frame(maxWidth: .infinity)

                        if aiInline {
                            ResizeHandle(orientation: .vertical, value: $layoutStore.layout.aiPanelWidth,
                                         range: LayoutLimits.aiPanelWidth, direction: -1)
                            AIPanel()
                                .frame(width: layout.aiPanelWidth)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }

                    if layout.showBottomPanel {
                        ResizeHandle(orientation: .horizontal, value: $layoutStore.layout.bottomPanelHeight,
                                     range: LayoutLimits.bottomPanelHeight, direction: -1)
                        BottomPanel()
                            .frame(height: layout.bottomPanelHeight)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding([.horizontal, .bottom], 10)
                .padding(.top, 4)
            }

            // Fenêtre étroite : le panneau IA s'ouvre par-dessus l'aperçu.
            if aiEnabled && !aiInline && aiOverlayOpen {
                HStack {
                    Spacer()
                    AIPanel()
                        .frame(width: min(layout.aiPanelWidth, windowWidth * 0.45))
                        .shadow(color: .black.opacity(0.35), radius: 24, x: -6)
                }
                .padding(.trailing, 10)
                .padding(.bottom, layout.showBottomPanel ? layout.bottomPanelHeight + 20 : 10)
                .padding(.top, 4)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if layoutStore.isFocusMode {
                VStack {
                    HStack {
                        Spacer()
                        Button { layoutStore.toggleFocusMode() } label: {
                            Label { Text(l: "focus.exit") } icon: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                        }
                        .buttonStyle(.glass)
                        .help(Text(l: "focus.exit.help"))
                    }
                    Spacer()
                }
                .padding(.top, 10)
                .padding(.trailing, 22)
                .transition(.opacity)
            }

            // Palette de commandes / ouverture rapide : un clic à côté la ferme.
            if palette.isPresented {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { palette.hide() }
                VStack {
                    CommandPaletteView()
                        .padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.18), value: palette.isPresented)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { windowWidth = $0 }
        // Anime l'ouverture/fermeture des panneaux, pas les redimensionnements à la souris.
        .animation(panelAnimation, value: [layout.showSidebar, layout.showCode, layout.showPreview,
                                           layout.showAIPanel, layout.showBottomPanel])
        .animation(panelAnimation, value: aiOverlayOpen)
        .animation(panelAnimation, value: layoutStore.isFocusMode)
        .frame(minWidth: 820, minHeight: 560)
        .toolbar { toolbarContent(showPreview: showPreview) }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .onAppear { live.refresh() }
        .onChange(of: settings.values.liveModeEnabled) { live.refresh() }
        // Une demande lancée ailleurs (erreur, menu de l'éditeur) ouvre le panneau IA.
        .onChange(of: chat.messages.count) { old, new in
            guard new > old, settings.values.aiAutoOpenPanelActive else { return }
            if windowWidth >= LayoutLimits.aiInlineMinimumWindowWidth {
                layoutStore.layout.showAIPanel = true
            } else {
                aiOverlayOpen = true
            }
        }
        .onChange(of: settings.values.livePreviewEnabled) { live.refresh() }
        .onChange(of: settings.values.previewUpdatesLive) { live.refresh() }
        .sheet(isPresented: Binding(
            get: { !settings.values.hasCompletedOnboarding },
            set: { if !$0 { settings.values.hasCompletedOnboarding = true } }
        )) {
            OnboardingView()
        }
        .sheet(isPresented: Binding(get: { packages.isPresented }, set: { packages.isPresented = $0 })) {
            PackagesView()
        }
        .sheet(isPresented: Binding(get: { history.isPresented }, set: { history.isPresented = $0 })) {
            HistoryView()
        }
        .sheet(isPresented: Binding(get: { snapshot.isPresented }, set: { snapshot.isPresented = $0 })) {
            CodeSnapshotView()
        }
        .alert(
            Text(l: "unsafe.title"),
            isPresented: Binding(get: { live.unsafeRunRequest != nil }, set: { if !$0 { live.unsafeRunRequest = nil } }),
            presenting: live.unsafeRunRequest
        ) { _ in
            Button(role: .destructive) { live.confirmUnsafeRun() } label: { Text(l: "unsafe.confirm") }
            Button(role: .cancel) { live.unsafeRunRequest = nil } label: { Text(l: "unsafe.cancel") }
        } message: { request in
            Text(l: "unsafe.message \(request.actions.joined(separator: ", "))")
        }
        .alert(
            Text(l: "error.file.title"),
            isPresented: Binding(get: { workspace.errorMessage != nil }, set: { if !$0 { workspace.errorMessage = nil } }),
            presenting: workspace.errorMessage
        ) { _ in
            Button(role: .cancel) { workspace.errorMessage = nil } label: { Text(l: "common.ok") }
        } message: { message in
            Text(verbatim: message)
        }
    }

    private var panelAnimation: Animation? {
        reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.12)
    }

    /// Bouton IA : bascule le panneau, ou la superposition si la fenêtre est étroite.
    private func toggleAI() {
        if windowWidth >= LayoutLimits.aiInlineMinimumWindowWidth {
            layoutStore.layout.showAIPanel.toggle()
        } else {
            aiOverlayOpen.toggle()
        }
    }

    /// Largeur du code en mode focus ; aucune limite sinon.
    private func focusCodeWidth(_ store: LayoutStore) -> CGFloat? {
        guard store.isFocusMode, store.layout.showCode, !store.layout.showPreview else { return nil }
        return 980
    }

    @ToolbarContentBuilder
    private func toolbarContent(showPreview: Bool) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { layoutStore.layout.showSidebar.toggle() } label: {
                Label { Text(l: "toolbar.sidebar") } icon: { Image(systemName: "sidebar.leading") }
            }
            .help(L("toolbar.sidebar"))
        }
        ToolbarItem(placement: .navigation) {
            LayoutPresetMenu()
        }
        ToolbarItem(placement: .principal) {
            RunControls()
        }
        // Le mini-lecteur n'apparaît que si Musique ou Spotify est ouvert.
        if settings.values.musicEnabled, settings.values.musicShowInToolbar,
           music.activeSource != nil || music.unauthorizedSource != nil {
            ToolbarItem(placement: .primaryAction) {
                MusicWidget()
            }
        }
        if settings.values.monitorShowInToolbar {
            ToolbarItem(placement: .primaryAction) {
                MonitorWidget()
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { layoutStore.layout.showPreview.toggle() } label: {
                Label { Text(l: "toolbar.preview") } icon: { Image(systemName: showPreview ? "eye.fill" : "eye.slash") }
            }
            .disabled(!settings.values.livePreviewEnabled)
            .help(L("toolbar.preview") + " (⌥⌘P)")
        }
        ToolbarItem(placement: .primaryAction) {
            Button { layoutStore.layout.showBottomPanel.toggle() } label: {
                Label { Text(l: "toolbar.bottom") } icon: { Image(systemName: "rectangle.bottomthird.inset.filled") }
            }
            .help(L("toolbar.bottom") + " (⌃`)")
        }
        if settings.values.aiEnabled {
            ToolbarItem(placement: .primaryAction) {
            Button(action: toggleAI) {
                Label { Text(l: "toolbar.ai") } icon: { Image(systemName: "sparkles") }
            }
            .help(L("toolbar.ai"))
            }
        }
    }
}

/// Zone centrale : code et aperçu côte à côte (ou en onglets si la place manque).
private struct CenterArea: View {
    let showCode: Bool
    let showPreview: Bool
    let compact: Bool
    @Binding var compactTab: CompactCenterTab
    @Environment(LayoutStore.self) private var layoutStore
    @Environment(LessonsModel.self) private var lessons

    var body: some View {
        @Bindable var layoutStore = layoutStore
        GeometryReader { geometry in
            let handleWidth: Double = 10
            let total = max(geometry.size.width - handleWidth, 1)
            HStack(spacing: 0) {
                if compact {
                    if compactTab == .code {
                        CodePane(compactTab: compactTabBinding)
                    } else {
                        VStack(spacing: 6) {
                            Picker(selection: $compactTab) {
                                Text(l: "center.code").tag(CompactCenterTab.code)
                                Text(l: "center.preview").tag(CompactCenterTab.preview)
                            } label: { EmptyView() }
                            .pickerStyle(.segmented)
                            .fixedSize()
                            rightPane
                        }
                    }
                } else {
                    if showCode {
                        CodePane(compactTab: .constant(nil))
                            .frame(width: showPreview ? total * layoutStore.layout.codeFraction : nil)
                    }
                    if showCode && showPreview {
                        FractionResizeHandle(fraction: $layoutStore.layout.codeFraction,
                                             totalWidth: total, range: LayoutLimits.codeFraction)
                    }
                    if showPreview {
                        rightPane
                    }
                }
            }
        }
        .frame(minWidth: 360)
    }

    /// À droite du code : la leçon ouverte, sinon l'aperçu.
    @ViewBuilder
    private var rightPane: some View {
        if lessons.isActive {
            LessonPane()
        } else {
            PreviewPane()
        }
    }

    private var compactTabBinding: Binding<CompactCenterTab?> {
        Binding(get: { compactTab }, set: { if let value = $0 { compactTab = value } })
    }
}

/// Préréglages de disposition en un clic.
private struct LayoutPresetMenu: View {
    @Environment(LayoutStore.self) private var layoutStore

    var body: some View {
        Menu {
            ForEach(LayoutPreset.allCases, id: \.self) { preset in
                Button { layoutStore.apply(preset) } label: {
                    Label { presetName(preset) } icon: { Image(systemName: presetIcon(preset)) }
                }
            }
        } label: {
            Label { Text(l: "layout.presets") } icon: { Image(systemName: "rectangle.3.group") }
        }
        .menuIndicator(.hidden)
        .help(L("layout.presets"))
    }
}

func presetName(_ preset: LayoutPreset) -> Text {
    switch preset {
    case .codeAndPreview: Text(l: "layout.codeAndPreview")
    case .codeOnly: Text(l: "layout.codeOnly")
    case .previewFullscreen: Text(l: "layout.previewFullscreen")
    case .lesson: Text(l: "layout.lesson")
    }
}

func presetIcon(_ preset: LayoutPreset) -> String {
    switch preset {
    case .codeAndPreview: "rectangle.split.2x1"
    case .codeOnly: "chevron.left.forwardslash.chevron.right"
    case .previewFullscreen: "eye"
    case .lesson: "graduationcap"
    }
}
