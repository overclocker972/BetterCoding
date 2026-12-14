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
    @Environment(TestsModel.self) private var tests

    var body: some View {
        @Bindable var layout = layout
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker(selection: $layout.layout.bottomTab) {
                    Text(l: "bottom.terminal").tag(BottomTab.terminal)
                    Text(l: "bottom.output").tag(BottomTab.output)
                    Text(problemsTitle).tag(BottomTab.problems)
                    Text(consoleTitle).tag(BottomTab.previewConsole)
                    Text(l: "bottom.debug").tag(BottomTab.debug)
                    Text(testsTitle).tag(BottomTab.tests)
                    Text(l: "bottom.variables").tag(BottomTab.variables)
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
                case .debug: DebugContent()
                case .tests: TestsContent()
                case .variables: VariablesContent()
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

    private var testsTitle: String {
        let count = tests.failureCount
        return count == 0 ? L("bottom.tests") : "\(L("bottom.tests")) (\(count))"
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
        case .debug:
            DebugControls()
        case .tests:
            TestsControls()
        case .variables:
            EmptyView()
        }
    }
}

// MARK: - Débogage

/// Boutons du débogueur : démarrer, continuer, pas à pas, arrêter.
struct DebugControls: View {
    @Environment(DebuggerModel.self) private var debugger
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 8) {
            switch debugger.state {
            case .idle:
                Button {
                    if let document = workspace.selected {
                        debugger.start(document, safeMode: settings.values.safeModeEnabled)
                    }
                } label: { Image(systemName: "ant.fill") }
                .help(L("debug.start"))
                .disabled(!debugger.isAvailable || workspace.selected?.language != .python)
            case .running:
                ProgressView().controlSize(.small)
                stopButton
            case .paused:
                button("play.fill", "debug.continue") { debugger.send(.resume) }
                button("arrow.turn.down.right", "debug.stepOver") { debugger.send(.stepOver) }
                button("arrow.down.to.line", "debug.stepInto") { debugger.send(.stepInto) }
                button("arrow.up.to.line", "debug.stepOut") { debugger.send(.stepOut) }
                stopButton
            }
        }
        .buttonStyle(.borderless)
    }

    private var stopButton: some View {
        button("stop.fill", "debug.stop") { debugger.stop() }
    }

    private func button(_ image: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: image) }
            .help(L(dynamic: key))
    }
}

private struct DebugContent: View {
    @Environment(DebuggerModel.self) private var debugger
    @Environment(WorkspaceSession.self) private var workspace

    var body: some View {
        if !debugger.isAvailable {
            message(systemImage: "exclamationmark.triangle", text: Text(l: "debug.unavailable"))
        } else if !debugger.isActive && debugger.output.stdout.isEmpty && debugger.output.stderr.isEmpty
                    && debugger.output.failureSummary == nil {
            if workspace.selected?.language == .python {
                message(systemImage: "ant", text: Text(l: "debug.hint"))
            } else {
                message(systemImage: "ant", text: Text(l: "debug.notPython"))
            }
        } else {
            HStack(spacing: 0) {
                if let pause = debugger.pause {
                    callStack(pause)
                        .frame(width: 200)
                    Divider()
                    variables(pause)
                        .frame(minWidth: 240, maxWidth: .infinity)
                    Divider()
                }
                programOutput
                    .frame(minWidth: 200, maxWidth: .infinity)
            }
        }
    }

    private func callStack(_ pause: DebugPause) -> some View {
        List {
            Section {
                ForEach(Array(pause.stack.enumerated()), id: \.offset) { index, frame in
                    Button {
                        workspace.reveal(line: frame.line)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: index == 0 ? "arrowtriangle.right.fill" : "circle.fill")
                                .font(.system(size: index == 0 ? 9 : 4))
                                .foregroundStyle(index == 0 ? Color.yellow : Color.secondary)
                                .frame(width: 10)
                            Text(verbatim: frame.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(verbatim: "\(frame.line)").foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.callout)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(l: "debug.callStack")
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func variables(_ pause: DebugPause) -> some View {
        List {
            Section {
                ForEach(pause.locals) { row($0) }
            } header: {
                Text(l: "debug.locals")
            }
            if !pause.globals.isEmpty, pause.function != "<module>" {
                Section {
                    ForEach(pause.globals) { row($0) }
                } header: {
                    Text(l: "debug.globals")
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ variable: VariableSnapshot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: variable.name).fontWeight(.medium)
            Text(verbatim: variable.type).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: variable.repr)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(2)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
    }

    private var programOutput: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(l: "debug.output").font(.caption).foregroundStyle(.secondary)
                    Text(Self.consoleText(debugger.output))
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !debugger.isActive, let summary = debugger.output.failureSummary {
                        Text(verbatim: "⚠︎ " + summary).font(.caption).foregroundStyle(.secondary)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(12)
            }
            .onChange(of: debugger.output.stdout) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private static func consoleText(_ output: PythonRunOutput) -> AttributedString {
        var text = AttributedString(output.stdout)
        var errors = AttributedString(output.stderr)
        errors.foregroundColor = .red
        text.append(errors)
        return text
    }

    private func message(systemImage: String, text: Text) -> some View {
        ContentUnavailableView { Label { text } icon: { Image(systemName: systemImage) } }
    }
}

// MARK: - Tests

/// Boutons des tests : tout lancer, fichier actif, arrêter.
struct TestsControls: View {
    @Environment(TestsModel.self) private var tests
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 8) {
            if tests.isRunning {
                ProgressView().controlSize(.small)
                Button { tests.stop() } label: { Image(systemName: "stop.fill") }
                    .help(L("tests.stop"))
            } else {
                Button { tests.runCurrentFile(safeMode: settings.values.safeModeEnabled) } label: {
                    Image(systemName: "doc.badge.gearshape")
                }
                .help(L("tests.runFile"))
                .disabled(!tests.canRunCurrentFile)
                Button { tests.runAll(safeMode: settings.values.safeModeEnabled) } label: {
                    Image(systemName: "play.fill")
                }
                .help(L("tests.runAll"))
            }
        }
        .buttonStyle(.borderless)
        .disabled(!tests.isAvailable)
    }
}

private struct TestsContent: View {
    @Environment(TestsModel.self) private var tests
    @Environment(PackagesModel.self) private var packages
    @Environment(AppSettings.self) private var settings
    @ViewState private var showOutput = false
    @ViewState private var expanded: Set<String> = []

    var body: some View {
        if !tests.isAvailable {
            message(systemImage: "exclamationmark.triangle", text: Text(l: "tests.noPython"))
        } else if tests.pytestMissing {
            ContentUnavailableView {
                Label { Text(l: "tests.missing") } icon: { Image(systemName: "shippingbox") }
            } description: {
                Text(l: "tests.missing.detail")
            } actions: {
                Button { packages.present(installing: "pytest") } label: { Text(l: "tests.install") }
            }
        } else if tests.results.isEmpty && tests.output.isEmpty && tests.errorMessage == nil {
            if tests.isRunning {
                ProgressView().controlSize(.small)
            } else {
                message(systemImage: "checkmark.diamond", text: Text(l: "tests.hint"))
            }
        } else {
            VStack(spacing: 0) {
                summary
                Divider()
                if showOutput || tests.results.isEmpty {
                    outputView
                } else {
                    resultList
                }
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            if let scope = tests.scopeName {
                Label { Text(verbatim: scope) } icon: { Image(systemName: "doc") }
                    .foregroundStyle(.secondary)
            }
            count(tests.passedCount, "checkmark.circle.fill", .green, "tests.passed")
            count(tests.failureCount, "xmark.circle.fill", .red, "tests.failed")
            count(tests.skippedCount, "minus.circle.fill", .secondary, "tests.skipped")
            if let collected = tests.collected, tests.isRunning {
                Text(l: "tests.progress \(tests.results.count) \(collected)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if let error = tests.errorMessage {
                Text(verbatim: "⚠︎ " + error).foregroundStyle(.red).lineLimit(1)
            } else if !tests.isRunning, tests.exitCode == 5 {
                Text(l: "tests.noneFound").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Toggle(isOn: $showOutput) { Text(l: "tests.showOutput") }
                .toggleStyle(.button)
                .controlSize(.small)
                .disabled(tests.output.isEmpty)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func count(_ value: Int, _ image: String, _ color: Color, _ key: String) -> some View {
        Label { Text(verbatim: "\(value)").monospacedDigit() } icon: {
            Image(systemName: image).foregroundStyle(value == 0 ? Color.secondary : color)
        }
        .help(L(dynamic: key))
    }

    private var resultList: some View {
        List {
            ForEach(tests.groups, id: \.file) { group in
                Section {
                    ForEach(group.results) { result in row(result) }
                } header: {
                    Text(verbatim: group.file)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ result: TestResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                icon(result.outcome)
                Button { tests.open(result) } label: {
                    Text(verbatim: result.name).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help(L("tests.reveal"))
                if !result.message.isEmpty {
                    Text(verbatim: result.message)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                if result.duration >= 0.01 {
                    Text(verbatim: String(format: "%.2f s", result.duration))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if !result.details.isEmpty {
                    Button {
                        if expanded.contains(result.id) { expanded.remove(result.id) } else { expanded.insert(result.id) }
                    } label: {
                        Image(systemName: expanded.contains(result.id) ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .help(L("tests.details"))
                }
            }
            if expanded.contains(result.id) {
                Text(verbatim: result.details)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 22)
            }
        }
        .font(.callout)
    }

    private func icon(_ outcome: TestResult.Outcome) -> some View {
        let (name, color): (String, Color) = switch outcome {
        case .passed: ("checkmark.circle.fill", .green)
        case .xfailed: ("checkmark.circle", .green)
        case .failed, .error: ("xmark.circle.fill", .red)
        case .xpassed: ("exclamationmark.circle.fill", .orange)
        case .skipped: ("minus.circle.fill", .secondary)
        }
        return Image(systemName: name).foregroundStyle(color).frame(width: 14)
            .help(L(dynamic: "tests.outcome.\(outcome.rawValue)"))
    }

    private var outputView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: tests.output.joined(separator: "\n"))
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(12)
            }
            .onChange(of: tests.output.count) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func message(systemImage: String, text: Text) -> some View {
        ContentUnavailableView { Label { text } icon: { Image(systemName: systemImage) } }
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
    @Environment(PackagesModel.self) private var packages

    var body: some View {
        if live.pythonUnavailable, workspace.selected?.language == .python {
            message(systemImage: "exclamationmark.triangle", text: Text(l: "output.noPython"))
        } else if let selected = workspace.selected, selected.language != .python,
                  CodeLanguage(fileName: selected.name) == nil {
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
                        if !live.outputIsStale, !live.isRunning, let module = Self.missingModule(output) {
                            let package = PythonPackages.suggestedPackage(forModule: module)
                            Button {
                                packages.present(installing: package)
                            } label: {
                                Label { Text(l: "packages.installMissing \(package)") } icon: { Image(systemName: "shippingbox") }
                            }
                            .controlSize(.small)
                            .help(L("packages.installMissing.help \(module)"))
                        }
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

    /// Module Python introuvable (`ModuleNotFoundError`), s'il y en a un.
    static func missingModule(_ output: PythonRunOutput) -> String? {
        guard let exception = output.exception, exception.name == "ModuleNotFoundError" else { return nil }
        return PythonPackages.missingModule(in: exception.message)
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
