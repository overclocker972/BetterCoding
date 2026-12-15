import SwiftUI
import AppKit
import DesignSystem
import SettingsStore

/// Réglages > Raccourcis : chaque action de l'app a un bouton qui enregistre
/// la prochaine combinaison tapée. Échap annule, ⌫ retire le raccourci.
/// Les menus, la palette et les bulles d'aide lisent ces réglages.
struct ShortcutsSettingsView: View {
    @Environment(AppSettings.self) private var settings
    /// Action dont on attend la nouvelle combinaison.
    @ViewState private var recording: ShortcutAction?
    /// Message affiché après un enregistrement (refus ou conflit).
    @ViewState private var message: String?
    @ViewState private var monitor: Any?

    var body: some View {
        Text(l: "shortcuts.intro").font(.callout).foregroundStyle(.secondary)
        if let message {
            Text(verbatim: message).font(.callout).foregroundStyle(.orange)
        }
        ForEach(ShortcutGroup.allCases, id: \.self) { group in
            Section {
                ForEach(ShortcutAction.allCases.filter { $0.group == group }, id: \.self) { action in
                    row(action)
                }
            } header: {
                Text(l: LocalizedStringKey(group.titleKey))
            }
        }
        Section {
            fixedRow("shortcuts.layoutPresets", "⌃⌘1 … 9")
            fixedRow("git.commit", "⌘↩")
            fixedRow("shortcuts.settings", "⌘,")
        } header: {
            Text(l: "shortcuts.group.fixed")
        }
        Button { resetAll() } label: { Text(l: "shortcuts.resetAll") }
            .disabled(settings.values.customShortcuts.isEmpty)
            .onDisappear { stopRecording() }
    }

    private func row(_ action: ShortcutAction) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                if settings.values.isCustomized(action) {
                    Button {
                        report(settings.values.resetShortcut(action))
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .help(L("shortcuts.reset"))
                }
                Button { toggleRecording(action) } label: {
                    Text(verbatim: label(for: action))
                        .font(.system(.body, design: .monospaced))
                        .frame(minWidth: 90)
                }
                .help(L("shortcuts.record"))
            }
        } label: {
            Text(l: LocalizedStringKey(action.titleKey))
        }
    }

    private func fixedRow(_ title: LocalizedStringKey, _ keys: String) -> some View {
        LabeledContent {
            Text(verbatim: keys)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
        } label: {
            Text(l: title)
        }
    }

    private func label(for action: ShortcutAction) -> String {
        if recording == action { return L("shortcuts.recording") }
        return settings.values.shortcutText(action) ?? L("shortcuts.none")
    }

    // MARK: - Enregistrement

    private func toggleRecording(_ action: ShortcutAction) {
        if recording == action { stopRecording(); return }
        stopRecording()
        message = nil
        recording = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event) }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    private func handle(_ event: NSEvent) {
        guard let action = recording else { return }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53, modifiers.isEmpty {  // Échap : annuler
            stopRecording()
            return
        }
        if event.keyCode == 51, modifiers.isEmpty {  // ⌫ : retirer le raccourci
            settings.values.setShortcut(nil, for: action)
            message = nil
            stopRecording()
            return
        }
        guard let combo = KeyCombo(event: event) else { return }
        switch combo.problem {
        case .reserved?:
            message = String(format: L("shortcuts.reserved"), combo.display)
            return
        case .needsModifier?:
            message = String(format: L("shortcuts.needsModifier"), combo.display)
            return
        case nil:
            break
        }
        report(settings.values.setShortcut(combo, for: action))
        stopRecording()
    }

    /// Prévient quand la combinaison a été retirée à d'autres actions.
    private func report(_ moved: [ShortcutAction]) {
        guard !moved.isEmpty else { message = nil; return }
        let names = moved.map { L(dynamic: $0.titleKey) }.joined(separator: ", ")
        message = String(format: L("shortcuts.moved"), names)
    }

    private func resetAll() {
        stopRecording()
        settings.values.resetAllShortcuts()
        message = nil
    }
}
