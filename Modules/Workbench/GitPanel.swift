import SwiftUI
import AppKit
import DesignSystem
import GitKit

/// Couleurs des statuts Git (explorateur, panneau, marge).
enum GitColors {
    static func color(for kind: GitChangeKind) -> Color {
        switch kind {
        case .modified, .typeChanged: .orange
        case .added, .untracked, .copied: .green
        case .deleted: .red
        case .renamed: .blue
        case .conflicted: .purple
        }
    }

    static func titleKey(for kind: GitChangeKind) -> String.LocalizationValue {
        switch kind {
        case .modified: "git.kind.modified"
        case .typeChanged: "git.kind.typeChanged"
        case .added: "git.kind.added"
        case .untracked: "git.kind.untracked"
        case .copied: "git.kind.copied"
        case .deleted: "git.kind.deleted"
        case .renamed: "git.kind.renamed"
        case .conflicted: "git.kind.conflicted"
        }
    }
}

/// Lettre de statut (M, A, D, U…) en couleur.
struct GitBadge: View {
    let kind: GitChangeKind

    var body: some View {
        Text(verbatim: kind.letter)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(GitColors.color(for: kind))
            .frame(minWidth: 12)
            .help(L(GitColors.titleKey(for: kind)))
            .accessibilityLabel(Text(L(GitColors.titleKey(for: kind))))
    }
}

/// Panneau Git de la barre latérale : branche, fichiers modifiés, commit.
struct GitPanel: View {
    @Environment(GitModel.self) private var git
    @Environment(WorkspaceSession.self) private var workspace
    @ViewState private var newBranchName: String?
    @ViewState private var pendingDiscard: GitFileChange?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !git.isGitAvailable {
                message("git.unavailable.title", "git.unavailable.message", systemImage: "exclamationmark.triangle")
            } else if git.isRepository {
                repositoryContent
            } else if git.hasLoaded {
                noRepository
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert(
            Text(l: "git.branch.new"),
            isPresented: Binding(get: { newBranchName != nil }, set: { if !$0 { newBranchName = nil } })
        ) {
            TextField(text: Binding(get: { newBranchName ?? "" }, set: { newBranchName = $0 })) {
                Text(l: "git.branch.name")
            }
            Button {
                let name = newBranchName ?? ""
                newBranchName = nil
                git.createBranch(name)
            } label: { Text(l: "git.branch.create") }
            Button(role: .cancel) { newBranchName = nil } label: { Text(l: "common.cancel") }
        }
        .confirmationDialog(
            Text(l: "git.discard.title"),
            isPresented: Binding(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } }),
            presenting: pendingDiscard
        ) { change in
            Button(role: .destructive) {
                pendingDiscard = nil
                git.discard(change)
            } label: { Text(l: "git.discard.confirm") }
            Button(role: .cancel) { pendingDiscard = nil } label: { Text(l: "common.cancel") }
        } message: { change in
            Text(L(change.isUntracked ? "git.discard.untracked \(change.fileName)" : "git.discard.message \(change.fileName)"))
        }
    }

    // MARK: - Dépôt

    private var repositoryContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            branchBar
            commitBox
            if let error = git.errorMessage {
                errorBanner(error)
            }
            changeLists
        }
    }

    private var branchBar: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(git.branches, id: \.self) { name in
                    Button {
                        git.switchBranch(to: name)
                    } label: {
                        if name == git.snapshot?.branch {
                            Label { Text(verbatim: name) } icon: { Image(systemName: "checkmark") }
                        } else {
                            Text(verbatim: name)
                        }
                    }
                }
                if !git.branches.isEmpty { Divider() }
                Button { newBranchName = "" } label: { Text(l: "git.branch.new") }
            } label: {
                Label {
                    Text(verbatim: git.snapshot?.branch ?? "HEAD").lineLimit(1)
                } icon: {
                    Image(systemName: "arrow.triangle.branch")
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(git.isBusy)
            .help(L("git.branch.switch"))
            if let snapshot = git.snapshot, snapshot.ahead > 0 || snapshot.behind > 0 {
                Text(verbatim: "↑\(snapshot.ahead) ↓\(snapshot.behind)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help(L("git.aheadBehind \(snapshot.ahead) \(snapshot.behind)"))
            }
            Spacer(minLength: 0)
            if git.isBusy { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 14)
    }

    private var commitBox: some View {
        @Bindable var git = git
        return VStack(alignment: .trailing, spacing: 6) {
            TextField(text: $git.commitMessage, axis: .vertical) {
                Text(l: "git.commit.placeholder")
            }
            .lineLimit(1...5)
            .textFieldStyle(.roundedBorder)
            .onSubmit { if git.canCommit { git.commit() } }
            HStack(spacing: 6) {
                Button { git.stageAll() } label: { Text(l: "git.stageAll") }
                    .disabled(git.isBusy || (git.snapshot?.unstaged.isEmpty ?? true))
                Spacer(minLength: 0)
                Button { git.commit() } label: {
                    Label { Text(l: "git.commit") } icon: { Image(systemName: "checkmark") }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!git.canCommit)
                .help(L("git.commit.help"))
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private var changeLists: some View {
        let snapshot = git.snapshot
        let staged = snapshot?.staged ?? []
        let unstaged = snapshot?.unstaged ?? []
        if staged.isEmpty && unstaged.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle").font(.title2).foregroundStyle(.secondary)
                Text(l: "git.clean").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !staged.isEmpty {
                        sectionHeader("git.staged", count: staged.count)
                        ForEach(staged) { change in
                            row(change, kind: change.staged ?? .modified, staged: true)
                        }
                    }
                    if !unstaged.isEmpty {
                        sectionHeader("git.changes", count: unstaged.count)
                        ForEach(unstaged) { change in
                            row(change, kind: change.isConflicted ? .conflicted : (change.unstaged ?? .modified), staged: false)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
    }

    private func sectionHeader(_ key: String.LocalizationValue, count: Int) -> some View {
        HStack {
            Text(L(key)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: "\(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private func row(_ change: GitFileChange, kind: GitChangeKind, staged: Bool) -> some View {
        GitChangeRow(
            change: change,
            kind: kind,
            staged: staged,
            isBusy: git.isBusy,
            open: { open(change) },
            stage: { git.stage(change) },
            unstage: { git.unstage(change) },
            discard: { pendingDiscard = change }
        )
    }

    private func open(_ change: GitFileChange) {
        guard let url = git.url(for: change), FileManager.default.fileExists(atPath: url.path) else { return }
        OpenPanels.openFile(url, in: workspace)
    }

    // MARK: - Pas de dépôt

    private var noRepository: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            ContentUnavailableView {
                Label { Text(l: "git.none.title") } icon: { Image(systemName: "arrow.triangle.branch") }
            } description: {
                Text(l: "git.none.message")
            } actions: {
                Button { git.initializeRepository() } label: { Text(l: "git.init") }
                    .buttonStyle(.borderedProminent)
                    .disabled(git.isBusy || workspace.projectRoot == nil)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let error = git.errorMessage { errorBanner(error) }
            Spacer(minLength: 0)
        }
    }

    private func message(_ title: String.LocalizationValue, _ text: String.LocalizationValue, systemImage: String) -> some View {
        ContentUnavailableView {
            Label { Text(L(title)) } icon: { Image(systemName: systemImage) }
        } description: {
            Text(L(text))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(verbatim: text)
                .font(.caption)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { git.errorMessage = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text(l: "common.close"))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.orange.opacity(0.12)))
        .padding(.horizontal, 14)
    }
}

/// Une ligne de la liste des modifications : nom, dossier, statut et boutons au survol.
private struct GitChangeRow: View {
    let change: GitFileChange
    let kind: GitChangeKind
    let staged: Bool
    let isBusy: Bool
    let open: () -> Void
    let stage: () -> Void
    let unstage: () -> Void
    let discard: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: change.fileName)
                .font(.callout)
                .foregroundStyle(kind == .deleted ? Color.secondary : Color.primary)
                .strikethrough(kind == .deleted)
                .lineLimit(1)
            Text(verbatim: folder)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
            if isHovered {
                if staged {
                    actionButton("minus", help: "git.unstage", action: unstage)
                } else {
                    if !change.isConflicted {
                        actionButton("arrow.uturn.backward", help: "git.discard", action: discard)
                    }
                    actionButton("plus", help: "git.stage", action: stage)
                }
            }
            GitBadge(kind: kind)
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: open)
        .contextMenu {
            Button(action: open) { Text(l: "file.open") }
            Divider()
            if staged {
                Button(action: unstage) { Text(l: "git.unstage") }
            } else {
                Button(action: stage) { Text(l: "git.stage") }
                if !change.isConflicted {
                    Button(role: .destructive, action: discard) { Text(l: "git.discard") }
                }
            }
        }
        .help(change.originalPath.map { "\($0) → \(change.path)" } ?? change.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var folder: String {
        let parts = change.path.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : ""
    }

    private func actionButton(_ systemImage: String, help: String.LocalizationValue, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(isBusy)
        .help(L(help))
        .accessibilityLabel(Text(L(help)))
    }
}
