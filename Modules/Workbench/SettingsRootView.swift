public import SwiftUI
import Core
import DesignSystem
import SettingsStore

/// Fenêtre de réglages : 10 sections, barre latérale en Liquid Glass.
/// Les sections encore vides se rempliront au fil des étapes.
public struct SettingsRootView: View {
    enum Section: String, CaseIterable, Identifiable {
        case general, editor, execution, ai, appearance, monitor, music, shortcuts, privacy, advanced
        var id: Self { self }

        var title: Text {
            switch self {
            case .general: Text(l: "settings.general")
            case .editor: Text(l: "settings.editor")
            case .execution: Text(l: "settings.execution")
            case .ai: Text(l: "settings.ai")
            case .appearance: Text(l: "settings.appearance")
            case .monitor: Text(l: "settings.monitor")
            case .music: Text(l: "settings.music")
            case .shortcuts: Text(l: "settings.shortcuts")
            case .privacy: Text(l: "settings.privacy")
            case .advanced: Text(l: "settings.advanced")
            }
        }

        var systemImage: String {
            switch self {
            case .general: "gearshape"
            case .editor: "character.cursor.ibeam"
            case .execution: "play.circle"
            case .ai: "sparkles"
            case .appearance: "paintpalette"
            case .monitor: "gauge.with.dots.needle.50percent"
            case .music: "music.note"
            case .shortcuts: "keyboard"
            case .privacy: "lock.shield"
            case .advanced: "wrench.and.screwdriver"
            }
        }
    }

    @Environment(AppSettings.self) private var settings
    @Environment(LayoutStore.self) private var layoutStore
    @ViewState private var selection: Section? = .general

    public init() {}

    public var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $selection) { section in
                Label { section.title } icon: { Image(systemName: section.systemImage) }
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            Form { content(for: selection ?? .general) }
                .formStyle(.grouped)
                .navigationTitle(selection?.title ?? Text(verbatim: ""))
        }
        .frame(width: 780, height: 540)
    }

    @ViewBuilder
    private func content(for section: Section) -> some View {
        @Bindable var settings = settings
        switch section {
        case .general:
            Picker(selection: $settings.values.interfaceLanguage) {
                Text(l: "settings.language.system").tag(InterfaceLanguage.system)
                Text(verbatim: "Français").tag(InterfaceLanguage.french)
                Text(verbatim: "English").tag(InterfaceLanguage.english)
            } label: { Text(l: "settings.language") }
            Text(l: "settings.language.restart").font(.caption).foregroundStyle(.secondary)
            LabeledContent {
                Button { settings.values.hasCompletedOnboarding = false } label: {
                    Text(l: "settings.onboarding.show")
                }
            } label: {
                Text(l: "settings.onboarding")
                Text(l: "settings.onboarding.help")
            }

        case .editor:
            Toggle(isOn: $settings.values.editorSoftWrap) { Text(l: "settings.softWrap") }
            Toggle(isOn: $settings.values.editorShowMinimap) { Text(l: "settings.minimap") }
            Toggle(isOn: $settings.values.editorBracketColors) {
                Text(l: "settings.bracketColors")
                Text(l: "settings.bracketColors.help")
            }
            Toggle(isOn: $settings.values.editorShowInlineValues) {
                Text(l: "settings.inlineValues")
                Text(l: "settings.inlineValues.help")
            }
            Toggle(isOn: $settings.values.editorLanguageServer) {
                Text(l: "settings.languageServer")
                Text(l: "settings.languageServer.help")
            }
            Toggle(isOn: $settings.values.editorSymbolHover) {
                Text(l: "settings.symbolHover")
                Text(l: "settings.symbolHover.help")
            }
            .disabled(!settings.values.editorLanguageServer)
            Toggle(isOn: $settings.values.editorRuff) {
                Text(l: "settings.ruff")
                Text(l: "settings.ruff.help")
            }
            LabeledContent {
                HStack {
                    Slider(value: $settings.values.editorFontSize, in: 10...24, step: 1)
                    Text(verbatim: "\(Int(settings.values.editorFontSize)) pt")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
            } label: { Text(l: "settings.fontSize") }
            HistorySettingsSection()

        case .execution:
            SwiftUI.Section {
                Toggle(isOn: $settings.values.liveModeEnabled) { Text(l: "settings.live") }
                LabeledContent {
                    HStack {
                        Slider(value: debounceBinding, in: 50...1000, step: 50)
                        Text(l: "settings.debounce.value \(settings.values.liveDebounceMilliseconds)")
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                } label: { Text(l: "settings.debounce") }
                .disabled(!settings.values.liveModeEnabled)
                Stepper(value: $settings.values.liveTimeoutSeconds, in: LayoutLimits.liveTimeoutSeconds) {
                    Text(l: "settings.timeout \(settings.values.liveTimeoutSeconds)")
                }
                Toggle(isOn: $settings.values.safeModeEnabled) {
                    Text(l: "settings.safeMode")
                    Text(l: "settings.safeMode.help")
                }
            }
            SwiftUI.Section {
                Toggle(isOn: $settings.values.livePreviewEnabled) {
                    Text(l: "settings.preview")
                    Text(l: "settings.preview.help")
                }
                Picker(selection: $settings.values.previewUpdatesLive) {
                    Text(l: "settings.preview.live").tag(true)
                    Text(l: "settings.preview.manual").tag(false)
                } label: { Text(l: "settings.preview.mode") }
                .disabled(!settings.values.livePreviewEnabled)
            }

        case .appearance:
            AppearanceSettingsView()

        case .privacy:
            Label { Text(l: "settings.privacy.local") } icon: { Image(systemName: "lock.fill") }

        case .advanced:
            Button(role: .destructive) {
                settings.resetToDefaults()
                layoutStore.layout = WorkspaceLayout()
            } label: { Text(l: "settings.reset") }

        case .monitor:
            MonitorSettingsView()

        case .ai:
            AISettingsView()

        case .music:
            MusicSettingsView()

        case .shortcuts:
            ShortcutsSettingsView()
        }
    }

    private var debounceBinding: Binding<Double> {
        Binding(
            get: { Double(settings.values.liveDebounceMilliseconds) },
            set: { settings.values.liveDebounceMilliseconds = Int($0).clamped(to: LayoutLimits.liveDebounceMilliseconds) }
        )
    }
}

/// Réglages de l'historique local des fichiers.
private struct HistorySettingsSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(HistoryModel.self) private var history
    @ViewState private var confirmsClear = false

    var body: some View {
        @Bindable var settings = settings
        SwiftUI.Section {
            Toggle(isOn: $settings.values.historyEnabled) {
                Text(l: "settings.history")
                Text(l: "settings.history.help")
            }
            Stepper(value: $settings.values.historyMaxEntries, in: 5...200, step: 5) {
                Text(l: "settings.history.max \(settings.values.historyMaxEntries)")
            }
            .disabled(!settings.values.historyEnabled)
            LabeledContent {
                Button(role: .destructive) { confirmsClear = true } label: { Text(l: "settings.history.clear") }
                    .disabled(history.totalSize == 0)
            } label: {
                Text(l: "settings.history.size")
                Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(history.totalSize), countStyle: .file))
            }
        } header: { Text(l: "settings.history.section") }
        .onAppear { history.refreshSize() }
        .confirmationDialog(Text(l: "settings.history.clear.title"), isPresented: $confirmsClear) {
            Button(role: .destructive) { history.clearAll() } label: { Text(l: "settings.history.clear") }
        } message: { Text(l: "settings.history.clear.message") }
    }
}
