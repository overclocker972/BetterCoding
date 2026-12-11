import SwiftUI
import DesignSystem
import SettingsStore
import LivePreview
import TerminalKit
import Execution
import AIEngine

/// Panneau du bas : Terminal · Sortie · Problèmes · Console de l'aperçu.
struct BottomPanel: View {
    @Environment(LayoutStore.self) private var layout
    @Environment(LiveCoordinator.self) private var live
    @Environment(PreviewSession.self) private var preview
    @Environment(TerminalSessions.self) private var terminals

    var body: some View {
        @Bindable var layout = layout
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker(selection: $layout.layout.bottomTab) {
                    Text(l: "bottom.terminal").tag(BottomTab.terminal)
                    Text(l: "bottom.output").tag(BottomTab.output)
                    Text(problemsTitle).tag(BottomTab.problems)
                    Text(consoleTitle).tag(BottomTab.previewConsole)
                } label: { EmptyView() }
                .pickerStyle(.segmented)
                .fixedSize()

                if layout.layout.bottomTab == .terminal {
                    TerminalTabStrip()
                }
                Spacer(minLength: 0)
                trailingActions
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Palette.editorChrome)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }

            Group {
                switch layout.layout.bottomTab {
                case .terminal: TerminalContent()
                case .output: OutputContent()
                case .problems: ProblemsContent()
                case .previewConsole: PreviewConsoleContent()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .solidPanel()
    }

    private var problemsTitle: String {
        let count = live.problems.count + preview.errorCount
        return count == 0 ? L("bottom.problems") : "\(L("bottom.problems")) (\(count))"
    }

    private var consoleTitle: String {
        let count = preview.consoleEntries.count
        return count == 0 ? L("bottom.console") : "\(L("bottom.console")) (\(count))"
    }

    @ViewBuilder
    private var trailingActions: some View {
        switch layout.layout.bottomTab {
        case .terminal:
            Button { terminals.newTab() } label: { Image(systemName: "plus") }
                .buttonStyle(.borderless)
                .help(L("bottom.terminal.new"))
        case .previewConsole:
            Button { preview.clearConsole() } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(L("bottom.console.clear"))
        case .output:
            if live.isRunning {
                ProgressView().controlSize(.small)
            }
        case .problems:
            EmptyView()
        }
    }
}

// MARK: - Terminal

private struct TerminalTabStrip: View {
    @Environment(TerminalSessions.self) private var terminals

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(terminals.tabs) { tab in
                    let isSelected = tab.id == (terminals.selected?.id)
                    HStack(spacing: 4) {
                        Image(systemName: tab.isRunning ? "terminal" : "terminal.fill").font(.caption2)
                        Text(verbatim: tab.title).font(.caption).lineLimit(1)
                        Button { terminals.close(tab) } label: { Image(systemName: "xmark").font(.caption2) }
                            .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(isSelected ? Color.accentColor.opacity(0.18) : .clear))
                    .contentShape(Capsule())
                    .onTapGesture { terminals.selectedID = tab.id }
                }
            }
        }
        .frame(maxWidth: 420)
    }
}

private struct TerminalContent: View {
    @Environment(TerminalSessions.self) private var terminals

    var body: some View {
        ZStack {
            Palette.editorBackground
            if let tab = terminals.selected {
                TerminalHostView(tab: tab)
            }
        }
        .onAppear { terminals.ensureOneTab() }
    }
}

// MARK: - Sortie

private struct OutputContent: View {
    @Environment(LiveCoordinator.self) private var live
    @Environment(AppSettings.self) private var settings
    @Environment(WorkspaceSession.self) private var workspace

    var body: some View {
        if live.pythonUnavailable {
            message(systemImage: "exclamationmark.triangle", text: Text(l: "output.noPython"))
        } else if workspace.selected?.language != .python {
            message(systemImage: "terminal", text: Text(l: "output.pythonOnly"))
        } else if let output = live.output {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.consoleText(output))
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        statusLine(output)
                        if settings.values.aiErrorHelpActive, !live.outputIsStale, !live.isRunning, let error = Self.errorText(output) {
                            AIErrorButtons(error: error)
                                .padding(.top, 2)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(12)
                    .opacity(live.outputIsStale ? 0.45 : 1)
                }
                .onChange(of: output.stdout) { proxy.scrollTo("end", anchor: .bottom) }
            }
        } else {
            message(systemImage: "terminal", text: Text(l: "output.empty"))
        }
    }

    /// Texte de l'erreur donné à l'IA, ou `nil` si l'exécution a réussi.
    static func errorText(_ output: PythonRunOutput) -> String? {
        guard let summary = output.failureSummary else { return nil }
        let stderr = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = stderr.isEmpty ? summary : stderr
        if let line = output.failureLine, !text.contains("line \(line)") {
            text = "line \(line): " + text
        }
        return text
    }

    /// stdout normal, puis stderr en rouge.
    private static func consoleText(_ output: PythonRunOutput) -> AttributedString {
        var text = AttributedString(output.stdout)
        var errors = AttributedString(output.stderr)
        errors.foregroundColor = .red
        text.append(errors)
        return text
    }

    @ViewBuilder
    private func statusLine(_ output: PythonRunOutput) -> some View {
        let text: Text? = {
            if live.outputIsStale { return Text(l: "output.stale") }
            if let summary = output.failureSummary { return Text(verbatim: "⚠︎ " + summary) }
            if let duration = output.durationMilliseconds { return Text(l: "output.done \(Int(duration.rounded()))") }
            return nil
        }()
        if let text {
            text.font(.caption).foregroundStyle(.secondary)
        }
    }

    private func message(systemImage: String, text: Text) -> some View {
        ContentUnavailableView { Label { text } icon: { Image(systemName: systemImage) } }
    }
}

// MARK: - Problèmes

private struct ProblemsContent: View {
    @Environment(LiveCoordinator.self) private var live
    @Environment(AppSettings.self) private var settings
    @Environment(PreviewSession.self) private var preview
    @Environment(WorkspaceSession.self) private var workspace

    var body: some View {
        let jsErrors = preview.consoleEntries.filter { $0.level == .error }
        if live.problems.isEmpty && jsErrors.isEmpty {
            ContentUnavailableView { Label { Text(l: "problems.none") } icon: { Image(systemName: "checkmark.seal") } }
        } else {
            List {
                ForEach(live.problems) { problem in
                    HStack(spacing: 6) {
                        row(icon: problem.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill",
                            color: problem.severity == .error ? .red : .orange,
                            message: problem.message, line: problem.line)
                        if problem.severity == .error, settings.values.aiErrorHelpActive {
                            FixProblemButton(error: Self.describe(problem.message, line: problem.line))
                        }
                    }
                }
                ForEach(jsErrors) { entry in
                    row(icon: "globe", color: .red, message: entry.text, line: entry.line)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    static func describe(_ message: String, line: Int?) -> String {
        line.map { "line \($0): \(message)" } ?? message
    }

    private func row(icon: String, color: Color, message: String, line: Int?) -> some View {
        Button {
            if let line { workspace.reveal(line: line) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon).foregroundStyle(color)
                Text(verbatim: message).frame(maxWidth: .infinity, alignment: .leading)
                if let line { Text(l: "problems.line \(line)").foregroundStyle(.secondary).monospacedDigit() }
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Petit bouton ✨ en bout de ligne d'erreur : demande une correction à l'IA.
private struct FixProblemButton: View {
    let error: String
    @Environment(AIChatModel.self) private var chat
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Button {
            chat.requestFix(of: error, workspace: workspace, settings: settings)
        } label: {
            Image(systemName: "sparkles")
        }
        .buttonStyle(.borderless)
        .help(L("ai.fix.button"))
        .disabled(chat.isGenerating || !chat.isAvailable)
    }
}

// MARK: - Console de l'aperçu

private struct PreviewConsoleContent: View {
    @Environment(PreviewSession.self) private var preview

    var body: some View {
        if preview.consoleEntries.isEmpty {
            ContentUnavailableView { Label { Text(l: "console.empty") } icon: { Image(systemName: "text.alignleft") } }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(preview.consoleEntries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: icon(entry.level)).foregroundStyle(color(entry.level)).font(.caption)
                                Text(verbatim: entry.text)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(entry.level == .error ? .red : .primary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(entry.date, format: .dateTime.hour().minute().second())
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 3)
                            .id(entry.id)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .onChange(of: preview.consoleEntries.last?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }

    private func icon(_ level: PreviewConsoleEntry.Level) -> String {
        switch level {
        case .error: "xmark.octagon.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .info: "info.circle"
        case .log, .debug: "chevron.right"
        }
    }

    private func color(_ level: PreviewConsoleEntry.Level) -> Color {
        switch level {
        case .error: .red
        case .warn: .orange
        case .info: .blue
        case .log, .debug: .secondary
        }
    }
}
