import SwiftUI
import DesignSystem
import Core
import Execution
import SettingsStore
import AIEngine

/// L'interface est-elle en français (textes des leçons) ?
@MainActor
var lessonsInFrench: Bool {
    (Bundle.module.preferredLocalizations.first ?? "fr").hasPrefix("fr")
}

// MARK: - Panneau de la leçon (à la place de l'aperçu)

/// Leçon ouverte : explication, consigne, vérification, indices, solution et quiz.
/// L'élève code dans l'éditeur, à gauche, dans le fichier de l'exercice.
struct LessonPane: View {
    @Environment(LessonsModel.self) private var lessons
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(AppSettings.self) private var settings
    @Environment(AIChatModel.self) private var chat
    @Environment(LayoutStore.self) private var layout
    @ViewState private var confirmsReset = false

    var body: some View {
        VStack(spacing: 0) {
            if let lesson = lessons.currentLesson {
                header(lesson)
                Divider().overlay(Palette.hairline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        NotebookMarkdownView(source: lesson.explanation.resolved(french: lessonsInFrench),
                                             fontSize: settings.values.editorFontSize)
                        taskSection(lesson)
                        resultSection(lesson)
                        hintsSection(lesson)
                        if !lesson.quiz.isEmpty { quizSection(lesson) }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(6)
        .glassPanel()
        .alert(Text(l: "lessons.reset.title"), isPresented: $confirmsReset) {
            Button(role: .destructive) {
                lessons.resetExercise(in: workspace, french: lessonsInFrench)
            } label: { Text(l: "lessons.reset.confirm") }
            Button(role: .cancel) {} label: { Text(l: "common.cancel") }
        } message: { Text(l: "lessons.reset.message") }
    }

    private func header(_ lesson: Lesson) -> some View {
        PanelHeader(systemImage: "graduationcap", title: Text(verbatim: lesson.title.resolved(french: lessonsInFrench))) {
            if lessons.currentRecord?.completed == true {
                Label { Text(l: "lessons.done") } icon: { Image(systemName: "checkmark.seal.fill") }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                Menu {
                    Button { exportReport(lesson, .html) } label: { Text(l: "lessons.report.html") }
                    Button { exportReport(lesson, .pdf) } label: { Text(l: "lessons.report.pdf") }
                } label: { Image(systemName: "square.and.arrow.up") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("lessons.report.help"))
            }
            Button {
                confirmsReset = true
            } label: { Image(systemName: "arrow.counterclockwise") }
            .buttonStyle(.borderless)
            .help(L("lessons.reset.help"))
            Button {
                lessons.close()
            } label: { Text(l: "lessons.quit") }
            .controlSize(.small)
            .help(L("lessons.quit.help"))
        }
    }

    // MARK: Consigne et vérification

    private func taskSection(_ lesson: Lesson) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text(l: "lessons.task") } icon: { Image(systemName: "pencil.and.list.clipboard") }
                .font(.headline)
            Text(verbatim: lesson.task.resolved(french: lessonsInFrench))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    workspace.saveAll()
                    if let source = lessons.exerciseSource(in: workspace) {
                        lessons.check(source: source, safeMode: settings.values.safeModeEnabled)
                    }
                } label: {
                    Label { Text(l: "lessons.check") } icon: { Image(systemName: "checkmark.circle") }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(lessons.isChecking)
                .help(L("lessons.check.help"))
                if lessons.isChecking { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
                Button {
                    requestReview(lesson)
                } label: {
                    Label { Text(l: "lessons.ai") } icon: { Image(systemName: "sparkles") }
                }
                .disabled(chat.isGenerating || !chat.isAvailable)
                .help(L("lessons.ai.help"))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.08)))
    }

    @ViewBuilder
    private func resultSection(_ lesson: Lesson) -> some View {
        if let result = lessons.lastResult {
            VStack(alignment: .leading, spacing: 8) {
                if result.allPassed {
                    Label { Text(l: "lessons.passed") } icon: { Image(systemName: "party.popper.fill") }
                        .font(.headline)
                        .foregroundStyle(.green)
                } else {
                    Text(l: "lessons.score \(result.passedCount) \(result.outcomes.count)")
                        .font(.headline)
                }
                if let failure = result.failure {
                    problem(failure)
                }
                if result.timedOut {
                    problem(L("lessons.timedOut"))
                }
                if let error = result.error {
                    HStack(alignment: .firstTextBaseline) {
                        problem(error.message)
                        if let line = error.line {
                            Button {
                                workspace.reveal(line: line)
                            } label: { Text(l: "lessons.error.line \(line)") }
                            .buttonStyle(.link)
                        }
                    }
                }
                ForEach(Array(zip(lesson.checks, result.outcomes).enumerated()), id: \.offset) { _, pair in
                    checkRow(pair.0, outcome: pair.1)
                }
                if !result.output.isEmpty {
                    Text(l: "lessons.output").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(verbatim: result.output)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(12)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.editorChrome))
                }
            }
        }
    }

    private func problem(_ text: String) -> some View {
        Label { Text(verbatim: text).textSelection(.enabled) } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func checkRow(_ check: LessonCheck, outcome: LessonCheckResult.Outcome) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch outcome {
            case .passed:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(verbatim: check.expression).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
            case .failed:
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                Text(verbatim: check.message.resolved(french: lessonsInFrench))
            case .error(let message):
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: check.message.resolved(french: lessonsInFrench))
                    Text(verbatim: message).font(.caption).foregroundStyle(.secondary)
                }
            case .notRun:
                Image(systemName: "circle.dashed").foregroundStyle(.secondary)
                Text(verbatim: check.message.resolved(french: lessonsInFrench)).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    // MARK: Indices et solution

    private func hintsSection(_ lesson: Lesson) -> some View {
        let shown = lessons.currentRecord?.hintsShown ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lesson.hints.prefix(shown).enumerated()), id: \.offset) { index, hint in
                Label {
                    Text(verbatim: hint.resolved(french: lessonsInFrench)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                }
                .accessibilityLabel(L("lessons.hint.number \(index + 1)"))
            }
            HStack(spacing: 8) {
                if shown < lesson.hints.count {
                    Button {
                        lessons.revealHint()
                    } label: {
                        Label { Text(l: "lessons.hint \(shown + 1) \(lesson.hints.count)") } icon: { Image(systemName: "lightbulb") }
                    }
                }
                if !lessons.showsSolution {
                    Button {
                        lessons.revealSolution()
                    } label: {
                        Label { Text(l: "lessons.solution.show") } icon: { Image(systemName: "eye") }
                    }
                    .disabled(!lessons.canShowSolution)
                    .help(lessons.canShowSolution ? L("lessons.solution.help") : L("lessons.solution.locked"))
                }
            }
            if lessons.showsSolution {
                Text(l: "lessons.solution").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(verbatim: lesson.solution)
                    .font(.system(size: settings.values.editorFontSize, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.editorChrome))
            }
        }
    }

    // MARK: Quiz

    private func quizSection(_ lesson: Lesson) -> some View {
        @Bindable var lessons = lessons
        return VStack(alignment: .leading, spacing: 12) {
            Label { Text(l: "lessons.quiz") } icon: { Image(systemName: "questionmark.bubble") }
                .font(.headline)
            ForEach(lesson.quiz) { question in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: question.question.resolved(french: lessonsInFrench))
                        .fontWeight(.medium)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(question.choices.enumerated()), id: \.offset) { index, choice in
                        choiceRow(question, index: index, choice: choice)
                    }
                    if lessons.quizSubmitted {
                        Text(verbatim: question.explanation.resolved(french: lessonsInFrench))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                if lessons.quizSubmitted {
                    let score = lesson.quiz.count { lessons.quizAnswers[$0.id] == $0.answer }
                    Text(l: "lessons.quiz.score \(score) \(lesson.quiz.count)").font(.headline)
                    Button { lessons.retryQuiz() } label: { Text(l: "lessons.quiz.retry") }
                } else {
                    Button { lessons.submitQuiz() } label: { Text(l: "lessons.quiz.submit") }
                        .disabled(lesson.quiz.contains { lessons.quizAnswers[$0.id] == nil })
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func choiceRow(_ question: QuizQuestion, index: Int, choice: LocalizedText) -> some View {
        let selected = lessons.quizAnswers[question.id] == index
        let submitted = lessons.quizSubmitted
        let icon: String
        let tint: Color
        if submitted && index == question.answer {
            icon = "checkmark.circle.fill"; tint = .green
        } else if submitted && selected {
            icon = "xmark.circle.fill"; tint = .red
        } else {
            icon = selected ? "largecircle.fill.circle" : "circle"; tint = selected ? .accentColor : .secondary
        }
        return Button {
            lessons.quizAnswers[question.id] = index
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(verbatim: choice.resolved(french: lessonsInFrench)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(submitted)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: IA

    /// L'IA relit l'exercice et guide l'élève, sans donner la solution.
    private func exportReport(_ lesson: Lesson, _ format: LessonReportExport.Format) {
        guard let report = lessons.currentReport(in: workspace, french: lessonsInFrench) else { return }
        LessonReportExport.export(report, lessonID: lesson.id, format: format)
    }

    private func requestReview(_ lesson: Lesson) {
        guard !chat.isGenerating, chat.isAvailable else { return }
        let url = lessons.exerciseURL(for: lesson).standardizedFileURL
        if let document = workspace.documents.first(where: { $0.url == url }) {
            workspace.select(document.id)
        }
        chat.syncContext(workspace: workspace, settings: settings)
        chat.errorOutput = lessons.resultSummary(french: lessonsInFrench)
        layout.layout.showAIPanel = true
        let task = lesson.task.resolved(french: lessonsInFrench)
        Task { await chat.ask(.lesson, question: L("lessons.ai.prompt \(task)"), display: L("lessons.ai.display")) }
    }
}

// MARK: - Liste des leçons (barre latérale)

/// Parcours, leçons et progression ; un clic ouvre la leçon.
struct LessonsListView: View {
    @Environment(LessonsModel.self) private var lessons
    @Environment(WorkspaceSession.self) private var workspace
    @Environment(LayoutStore.self) private var layout
    @Environment(AppSettings.self) private var settings
    @Environment(AIChatModel.self) private var chat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                generatorSection
                ForEach(lessons.courses) { course in
                    courseSection(course)
                }
                if !lessons.progress.generated.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l: "lessons.generated").font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                        ForEach(lessons.progress.generated) { lesson in
                            row(lesson)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        lessons.removeGenerated(lesson)
                                    } label: {
                                        Label { Text(l: "lessons.generate.remove") } icon: { Image(systemName: "trash") }
                                    }
                                }
                        }
                    }
                }
                if let message = lessons.errorMessage {
                    Text(verbatim: message).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(10)
        }
    }

    /// L'IA invente un exercice au niveau de l'élève (sujet facultatif).
    private var generatorSection: some View {
        @Bindable var lessons = lessons
        return VStack(alignment: .leading, spacing: 6) {
            Text(l: "lessons.generate.title").font(.subheadline.weight(.semibold))
            TextField(L("lessons.generate.topic"), text: $lessons.generationTopic)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit(generate)
            Button(action: generate) {
                HStack(spacing: 6) {
                    if lessons.isGenerating {
                        ProgressView().controlSize(.mini)
                        Text(l: "lessons.generate.running")
                    } else {
                        Image(systemName: "sparkles")
                        Text(l: "lessons.generate.button")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .controlSize(.small)
            .disabled(lessons.isGenerating)
        }
        .padding(.horizontal, 6)
    }

    private func generate() {
        guard !lessons.isGenerating else { return }
        let provider = chat.provider(for: .lessons)
        guard provider.availability().isAvailable else {
            lessons.errorMessage = L("lessons.generate.noAI")
            return
        }
        let level = AILevel(rawValue: settings.values.experienceLevel.rawValue) ?? .beginner
        let topic = lessons.generationTopic
        let safeMode = settings.values.safeModeEnabled
        Task {
            let lesson = await lessons.generate(topic: topic, level: level, french: lessonsInFrench, safeMode: safeMode) { request in
                try await provider.respond(request)
            }
            if let lesson {
                lessons.generationTopic = ""
                lessons.start(lesson, workspace: workspace, layout: layout, french: lessonsInFrench)
            }
        }
    }

    private func courseSection(_ course: LessonCourse) -> some View {
        let done = lessons.progress.completedCount(in: course)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: course.title.resolved(french: lessonsInFrench)).font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Text(verbatim: "\(done)/\(course.lessons.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            ProgressView(value: lessons.progress.fraction(of: course))
                .padding(.horizontal, 6)
            if let next = lessons.progress.nextLesson(in: course) {
                Button {
                    lessons.start(next, workspace: workspace, layout: layout, french: lessonsInFrench)
                } label: {
                    Label { Text(l: done == 0 ? "lessons.begin" : "lessons.continue") } icon: { Image(systemName: "play.fill") }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .padding(.horizontal, 6)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(course.lessons) { lesson in
                    row(lesson)
                }
            }
        }
    }

    private func row(_ lesson: Lesson) -> some View {
        let record = lessons.progress.record(for: lesson.id)
        let current = lessons.currentLessonID == lesson.id
        return Button {
            lessons.start(lesson, workspace: workspace, layout: layout, french: lessonsInFrench)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: record.completed ? "checkmark.circle.fill" : (record.attempts > 0 ? "circle.lefthalf.filled" : "circle"))
                    .foregroundStyle(record.completed ? Color.green : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: lesson.title.resolved(french: lessonsInFrench))
                        .fontWeight(current ? .semibold : .regular)
                    Text(verbatim: lesson.summary.resolved(french: lessonsInFrench))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(current ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}
