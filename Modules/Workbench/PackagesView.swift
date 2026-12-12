import SwiftUI
import Execution
import DesignSystem

/// Feuille « Paquets Python » : installer / supprimer avec pip,
/// pour tous les projets ou dans le `.venv` du projet.
struct PackagesView: View {
    @Environment(PackagesModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @ViewState private var pendingRemoval: InstalledPackage?

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            header
            Picker(selection: $model.scope) {
                Text(l: "packages.scope.user").tag(PackagesModel.Scope.user)
                Text(l: "packages.scope.project").tag(PackagesModel.Scope.project)
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(model.isBusy)

            if model.scope == .project, model.projectEnvironment == nil {
                noEnvironment
            } else {
                installField
                packageList
            }

            if let message = model.errorMessage {
                Label {
                    Text(verbatim: message).textSelection(.enabled).lineLimit(6)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
            }
            if !model.log.isEmpty || model.isBusy {
                logView
            }
            footer
        }
        .padding(20)
        .frame(width: 560, height: 560)
        .onChange(of: model.scope) { Task { await model.refresh() } }
        .task { await model.refresh() }
        .confirmationDialog(
            Text(l: "packages.remove.title \(pendingRemoval?.name ?? "")"),
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { package in
            Button(role: .destructive) { model.uninstall(package) } label: { Text(l: "packages.remove") }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(l: "packages.title").font(.title2.bold())
            Group {
                if model.isUnavailable {
                    Text(l: "packages.unavailable")
                } else if let version = model.pythonVersion {
                    Text(l: "packages.subtitle \(version)")
                } else {
                    Text(l: "packages.loading")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    private var noEnvironment: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox").font(.system(size: 34)).foregroundStyle(.secondary)
            Text(l: "packages.noVenv.body \(model.projectFolder.lastPathComponent)")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { model.createEnvironment() } label: { Text(l: "packages.createVenv") }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy || model.isUnavailable)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var installField: some View {
        @Bindable var model = model
        return HStack {
            TextField(text: $model.query, prompt: Text(l: "packages.install.prompt")) {
                Text(l: "packages.install.label")
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .onSubmit { model.install() }
            Button { model.install() } label: { Text(l: "packages.install") }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isBusy || model.isUnavailable || PythonPackages.specs(from: model.query).isEmpty)
        }
    }

    private var packageList: some View {
        List {
            if model.packages.isEmpty, !model.isLoadingList {
                Text(l: "packages.empty").foregroundStyle(.secondary)
            }
            ForEach(model.packages) { package in
                HStack {
                    Text(verbatim: package.name)
                    Spacer()
                    Text(verbatim: package.version).foregroundStyle(.secondary).monospacedDigit()
                    Button {
                        pendingRemoval = package
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(L("packages.remove"))
                    .accessibilityLabel(Text(l: "packages.remove.title \(package.name)"))
                    .disabled(model.isBusy)
                }
            }
        }
        .overlay {
            if model.isLoadingList { ProgressView().controlSize(.small) }
        }
        .frame(minHeight: 160)
    }

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { index, line in
                        Text(verbatim: line).id(index)
                    }
                }
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .frame(height: 110)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            .onChange(of: model.log.count) { proxy.scrollTo(model.log.count - 1, anchor: .bottom) }
        }
    }

    private var footer: some View {
        HStack {
            if model.isBusy {
                ProgressView().controlSize(.small)
                Button { model.cancel() } label: { Text(l: "packages.cancel") }
            }
            Spacer()
            Text(l: "packages.network")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button { dismiss() } label: { Text(l: "common.done") }
                .keyboardShortcut(.cancelAction)
        }
    }
}
