import SwiftUI
import AppKit
import Core
import DesignSystem

/// Feuille « Historique local » : les versions gardées d'un fichier, ce qui a changé
/// depuis chacune, et la restauration en un clic.
struct HistoryView: View {
    @Environment(HistoryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @ViewState private var showsFullVersion = false
    @ViewState private var confirmsRestore = false
    @ViewState private var confirmsClear = false

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.entries.isEmpty {
                empty
            } else {
                HSplitView {
                    List(selection: $model.selectedEntryID) {
                        ForEach(model.entries) { entry in
                            row(entry).tag(entry.id)
                        }
                    }
                    .listStyle(.sidebar)
                    .frame(minWidth: 210, idealWidth: 230, maxWidth: 300)

                    detail.frame(minWidth: 420)
                }
            }
            footer
        }
        .padding(20)
        .frame(width: 880, height: 580)
        .confirmationDialog(
            Text(l: "history.restore.title"),
            isPresented: $confirmsRestore
        ) {
            Button { model.restore() } label: { Text(l: "history.restore") }
        } message: {
            Text(l: "history.restore.message")
        }
        .confirmationDialog(
            Text(l: "history.clearFile.title"),
            isPresented: $confirmsClear
        ) {
            Button(role: .destructive) { model.clearCurrent() } label: { Text(l: "history.clearFile") }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l: "history.title").font(.title2.bold())
            if let target = model.target {
                Text(verbatim: target.path(percentEncoded: false))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 34)).foregroundStyle(.secondary)
            Text(l: "history.empty").multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ entry: LocalHistory.Entry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.date, format: .relative(presentation: .named))
                .font(.body)
            HStack(spacing: 4) {
                Image(systemName: Self.symbol(for: entry.reason))
                Text(l: Self.reasonKey(for: entry.reason))
                Text(verbatim: "·")
                Text(entry.date, format: .dateTime.hour().minute().second())
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker(selection: $showsFullVersion) {
                    Text(l: "history.mode.diff").tag(false)
                    Text(l: "history.mode.full").tag(true)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if let diff = model.diff, !showsFullVersion {
                    if diff.isEmpty {
                        Text(l: "history.diff.same").foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: "+\(diff.added)").foregroundStyle(.green)
                        Text(verbatim: "−\(diff.removed)").foregroundStyle(.red)
                        Text(l: "history.diff.since").foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout.monospacedDigit())

            Group {
                if showsFullVersion || model.isDiffTooLarge {
                    fullVersion
                } else if let diff = model.diff {
                    diffView(diff)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        }
    }

    private var fullVersion: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(verbatim: model.selectedText ?? "")
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(10)
        }
    }

    private func diffView(_ diff: HistoryDiff.Result) -> some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(diff.rows) { row in
                    diffRow(row)
                }
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func diffRow(_ row: HistoryDiff.Row) -> some View {
        switch row.kind {
        case .skipped(let count):
            Text(l: "history.diff.hidden \(count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
        case .same, .added, .removed:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: row.oldLine.map(String.init) ?? "")
                    .frame(width: 36, alignment: .trailing)
                Text(verbatim: row.newLine.map(String.init) ?? "")
                    .frame(width: 36, alignment: .trailing)
                Text(verbatim: Self.marker(row.kind))
                    .frame(width: 10)
                Text(verbatim: row.text.isEmpty ? " " : row.text)
                    .fixedSize()
            }
            .font(.system(.callout, design: .monospaced))
            .foregroundStyle(row.kind == .same ? .secondary : .primary)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Self.background(row.kind))
        }
    }

    private var footer: some View {
        HStack {
            Button(role: .destructive) { confirmsClear = true } label: { Text(l: "history.clearFile") }
                .disabled(model.entries.isEmpty)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.selectedText ?? "", forType: .string)
            } label: {
                Label { Text(l: "history.copy") } icon: { Image(systemName: "doc.on.doc") }
            }
            .disabled(model.selectedText == nil)
            Button { confirmsRestore = true } label: {
                Label { Text(l: "history.restore") } icon: { Image(systemName: "arrow.uturn.backward") }
            }
            .disabled(model.selectedText == nil || model.selectedText == model.currentText)
            Button { dismiss() } label: { Text(l: "history.close") }
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Aides

    private static func marker(_ kind: HistoryDiff.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "−"
        default: ""
        }
    }

    private static func background(_ kind: HistoryDiff.Kind) -> Color {
        switch kind {
        case .added: .green.opacity(0.16)
        case .removed: .red.opacity(0.16)
        default: .clear
        }
    }

    private static func symbol(for reason: LocalHistory.Reason) -> String {
        switch reason {
        case .opened: "folder"
        case .saved: "square.and.arrow.down"
        case .beforeRestore: "arrow.uturn.backward"
        case .beforeAI: "sparkles"
        }
    }

    private static func reasonKey(for reason: LocalHistory.Reason) -> LocalizedStringKey {
        switch reason {
        case .opened: "history.reason.opened"
        case .saved: "history.reason.saved"
        case .beforeRestore: "history.reason.beforeRestore"
        case .beforeAI: "history.reason.beforeAI"
        }
    }
}
