import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LocalModels
import LocalInference
import DesignSystem

/// Réglages → IA → Modèles locaux : modèles installés, import d'un GGUF et catalogue à télécharger.
struct LocalModelsSection: View {
    @Environment(LocalModelsModel.self) private var models
    @ViewState private var importing = false
    @ViewState private var pendingDelete: InstalledModel?

    var body: some View {
        Section {
            if models.installed.isEmpty {
                Text(l: "models.installed.empty")
                    .foregroundStyle(.secondary)
            }
            ForEach(models.installed) { model in
                InstalledModelRow(model: model, onDelete: { pendingDelete = model })
            }

            HStack {
                Button {
                    importing = true
                } label: {
                    Label { Text(l: "models.import") } icon: { Image(systemName: "square.and.arrow.down") }
                }
                .disabled(models.isImporting)
                if models.isImporting {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button {
                    try? FileManager.default.createDirectory(at: models.library.directory,
                                                             withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([models.library.directory])
                } label: {
                    Text(l: "models.showInFinder")
                }
            }
            if let error = models.libraryError {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        } header: {
            Text(l: "models.installed")
        } footer: {
            Text(String(format: L("models.total"), ModelCompatibility.format(bytes: models.totalSize)))
                .foregroundStyle(.secondary)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { models.importModel(at: url) }
        }
        .confirmationDialog(
            Text(String(format: L("models.delete.confirm"), pendingDelete?.displayName ?? "")),
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
        ) {
            Button(role: .destructive) {
                if let model = pendingDelete { models.delete(model) }
                pendingDelete = nil
            } label: {
                Text(l: "models.delete")
            }
        }
        .onAppear { models.refresh() }

        Section {
            ForEach(ModelCatalog.models) { model in
                CatalogModelRow(model: model)
            }
        } header: {
            Text(l: "models.catalog")
        } footer: {
            Text(String(format: L("models.ram"), ModelCompatibility.format(bytes: ModelCompatibility.physicalMemory)))
                .foregroundStyle(.secondary)
        }

        MLXSection()
    }
}

/// Moteur MLX (Apple) : installation à la demande, puis catalogue de modèles MLX.
private struct MLXSection: View {
    @Environment(LocalModelsModel.self) private var models
    @ViewState private var confirmUninstall = false

    var body: some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l: "mlx.engine")
                    Text(l: models.mlxInstalled ? "mlx.engine.ready" : "mlx.engine.summary")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if models.mlxInstalling {
                    ProgressView().controlSize(.small)
                    Button { models.cancelMLXInstall() } label: { Text(l: "common.cancel") }
                } else if models.mlxInstalled {
                    Label { Text(l: "models.installed.badge") } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    .font(.caption)
                    Button(role: .destructive) { confirmUninstall = true } label: { Text(l: "mlx.uninstall") }
                } else {
                    Button { models.installMLX() } label: {
                        Text(String(format: L("mlx.install"), ModelCompatibility.format(bytes: MLXRuntime.approximateSize)))
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            if models.mlxInstalling, !models.mlxLog.isEmpty {
                Text(verbatim: models.mlxLog)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let error = models.mlxError {
                Text(error).foregroundStyle(.red).font(.caption).textSelection(.enabled)
            }
            ForEach(MLXCatalog.models) { model in
                MLXCatalogRow(model: model)
            }
        } header: {
            Text(l: "mlx.catalog")
        } footer: {
            Text(l: "mlx.footer").foregroundStyle(.secondary)
        }
        .confirmationDialog(Text(l: "mlx.uninstall.confirm"), isPresented: $confirmUninstall) {
            Button(role: .destructive) { models.uninstallMLX() } label: { Text(l: "mlx.uninstall") }
        }
    }
}

/// Un modèle MLX du catalogue : taille, mémoire estimée, téléchargement (pause et reprise).
private struct MLXCatalogRow: View {
    @Environment(LocalModelsModel.self) private var models
    let model: MLXCatalogModel

    var body: some View {
        let key = model.folderName
        let memory = ModelCompatibility.estimatedMemory(fileSize: model.approximateSize, contextSize: 4096)
        let fit = ModelCompatibility.fit(memory: memory)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.name)
                    Text(L(dynamic: model.summaryKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                actions(key: key, fit: fit)
            }
            Label {
                Text(verbatim: String(format: L("models.estimate"),
                                      ModelCompatibility.format(bytes: model.approximateSize),
                                      ModelCompatibility.format(bytes: memory),
                                      L(dynamic: fit.messageKey)))
            } icon: {
                Image(systemName: fit == .comfortable ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(fit == .comfortable ? .green : (fit == .tight ? .orange : .red))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let progress = models.downloads[key] {
                if let fraction = progress.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            if let error = models.errors[key] {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func actions(key: String, fit: ModelFit) -> some View {
        if models.isInstalled(key) {
            Label { Text(l: "models.installed.badge") } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .font(.caption)
        } else if models.downloads[key] != nil {
            Button { models.cancel(key) } label: { Text(l: "models.pause") }
        } else if let received = models.paused[key] {
            Text(verbatim: ModelCompatibility.format(bytes: received))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button { models.discard(model) } label: { Text(l: "models.abandon") }
            Button { models.download(model) } label: { Text(l: "models.resume") }
                .buttonStyle(.borderedProminent)
        } else {
            Button { models.download(model) } label: { Text(l: "models.download") }
                .disabled(fit == .tooLarge)
                .help(fit == .tooLarge ? L("models.fit.tooLarge") : "")
        }
    }
}

/// Un modèle installé : taille, mémoire estimée, utilisation et suppression.
private struct InstalledModelRow: View {
    @Environment(LocalModelsModel.self) private var models
    let model: InstalledModel
    let onDelete: () -> Void

    var body: some View {
        let memory = models.estimatedMemory(of: model)
        let id = ProviderChoice.id(for: model)
        let selected = models.selectedID == id
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: model.catalogModel?.name ?? model.displayName)
                    if let quantization = model.quantization {
                        Text(verbatim: quantization.rawValue)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(verbatim: details(memory: memory))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.format == .mlx {
                Text(verbatim: "MLX")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
            }
            if selected {
                Label { Text(l: "models.inUse") } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .font(.caption)
            } else if model.format == .mlx && !models.mlxInstalled {
                Text(l: "mlx.unavailable.runtime").font(.caption).foregroundStyle(.secondary)
            } else {
                Button { models.select(id) } label: { Text(l: "models.use") }
            }
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help(L("models.delete"))
        }
    }

    private func details(memory: Int64) -> String {
        let disk = ModelCompatibility.format(bytes: model.sizeOnDisk)
        let ram = ModelCompatibility.format(bytes: memory)
        let fit = L(dynamic: ModelCompatibility.fit(memory: memory).messageKey)
        return String(format: L("models.details"), disk, ram, fit)
    }
}

/// Un modèle du catalogue : choix de la quantization, puis téléchargement (avec pause et reprise).
private struct CatalogModelRow: View {
    @Environment(LocalModelsModel.self) private var models
    let model: CatalogModel
    @ViewState private var quantization: Quantization?

    var body: some View {
        let quantization = quantization ?? ModelCompatibility.recommendedQuantization(for: model)
        let fileName = model.fileName(quantization)
        let memory = models.estimatedMemory(of: model, quantization)
        let fit = ModelCompatibility.fit(memory: memory)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.name)
                    Text(L(dynamic: model.summaryKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker(selection: Binding(get: { quantization }, set: { self.quantization = $0 })) {
                    ForEach(Quantization.allCases, id: \.self) { q in
                        Text(verbatim: q.rawValue).tag(q)
                    }
                } label: {
                    EmptyView()
                }
                .labelsHidden()
                .fixedSize()
                .disabled(models.downloads[fileName] != nil)
            }

            HStack {
                Label {
                    Text(verbatim: String(format: L("models.estimate"),
                                          ModelCompatibility.format(bytes: model.estimatedFileSize(quantization)),
                                          ModelCompatibility.format(bytes: memory),
                                          L(dynamic: fit.messageKey)))
                } icon: {
                    Image(systemName: fit == .comfortable ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(fit == .comfortable ? .green : (fit == .tight ? .orange : .red))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                actions(fileName: fileName, quantization: quantization, fit: fit)
            }

            if let progress = models.downloads[fileName] {
                if let fraction = progress.fraction {
                    ProgressView(value: fraction) {
                        EmptyView()
                    } currentValueLabel: {
                        Text(verbatim: progressText(progress))
                    }
                } else {
                    ProgressView {
                        Text(verbatim: progressText(progress))
                    }
                    .progressViewStyle(.linear)
                }
            }
            if let error = models.errors[fileName] {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func actions(fileName: String, quantization: Quantization, fit: ModelFit) -> some View {
        if models.isInstalled(fileName) {
            Label { Text(l: "models.installed.badge") } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .font(.caption)
        } else if models.downloads[fileName] != nil {
            Button { models.cancel(fileName) } label: { Text(l: "models.pause") }
        } else if let received = models.paused[fileName] {
            Text(verbatim: ModelCompatibility.format(bytes: received))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button { models.discard(fileName) } label: { Text(l: "models.abandon") }
            Button { models.download(model, quantization) } label: { Text(l: "models.resume") }
                .buttonStyle(.borderedProminent)
        } else {
            Button { models.download(model, quantization) } label: { Text(l: "models.download") }
                .disabled(fit == .tooLarge)
                .help(fit == .tooLarge ? L("models.fit.tooLarge") : "")
        }
    }

    private func progressText(_ progress: LocalModelsModel.Progress) -> String {
        let received = ModelCompatibility.format(bytes: progress.received)
        guard let total = progress.total else { return received }
        return String(format: L("models.progress"), received, ModelCompatibility.format(bytes: total))
    }
}
