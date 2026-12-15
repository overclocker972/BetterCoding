import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Observation
import Core
import DesignSystem
import SettingsStore

/// Capture stylée : un morceau de code sur un fond en dégradé, en image PNG
/// à copier ou à enregistrer (pour un exposé, un message, un réseau social).
@MainActor
@Observable
final class SnapshotModel {
    /// Code montré (lignes choisies, indentation commune retirée).
    var code = ""
    var fileName = ""
    var language = SyntaxLanguage.plain
    /// Numéro de la première ligne montrée.
    var firstLine = 1
    var isPresented = false

    var preset = GradientPreset.nebula
    var themeID = CodeTheme.dark.id
    var showsWindow = true
    var showsLineNumbers = true
    var padding: Double = 48
    /// Message court après « Copier » ou « Enregistrer ».
    var status: String?

    var theme: CodeTheme { CodeTheme.named(themeID) }

    /// Ouvre la fenêtre avec la sélection du document (lignes entières), ou tout le fichier.
    func present(_ document: EditorDocument, viewState: EditorViewState?, preset: GradientPreset) {
        let excerpt = CodeExport.excerpt(of: document.text,
                                         selectionLocation: viewState?.selectionLocation ?? 0,
                                         selectionLength: viewState?.selectionLength ?? 0,
                                         maxLines: 120)
        code = excerpt.text
        firstLine = excerpt.firstLine
        fileName = document.name
        language = SyntaxLanguage(fileName: document.name)
        self.preset = preset
        status = nil
        isPresented = true
    }

    /// Image PNG de la carte (2 × pour un rendu net).
    func pngData(scale: CGFloat = 2) -> Data? {
        let renderer = ImageRenderer(content: SnapshotCard(model: self))
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: image)
        return bitmap.representation(using: .png, properties: [:])
    }

    func copyImage() {
        guard let data = pngData() else { status = L("snapshot.error"); return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
        status = L("snapshot.copied")
    }

    func saveImage() {
        guard let data = pngData() else { status = L("snapshot.error"); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = (fileName as NSString).deletingPathExtension + ".png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            status = L("snapshot.saved")
        } catch {
            CodeExportPanels.fail(error)
        }
    }
}

/// La carte elle-même : fond en dégradé, fenêtre aux couleurs du thème, code coloré.
/// Sert à l'aperçu et à l'image (ImageRenderer).
struct SnapshotCard: View {
    let model: SnapshotModel

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 0) {
            if model.showsWindow {
                HStack(spacing: 7) {
                    Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
                    Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 11, height: 11)
                    Spacer(minLength: 12)
                    Text(verbatim: model.fileName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: NSColor(hex: theme.lineNumber)))
                    Spacer(minLength: 12)
                    Color.clear.frame(width: 47, height: 1)
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 4)
            }
            Text(AttributedString(CodeExportPanels.attributedCode(
                model.code, language: model.language, theme: theme, fontSize: 13,
                lineNumbers: model.showsLineNumbers, firstLine: model.firstLine)))
                .fixedSize()
                .padding(.horizontal, 18)
                .padding(.vertical, model.showsWindow ? 14 : 18)
        }
        .background(Color(nsColor: NSColor(hex: theme.background)), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(theme.isDark ? 0.12 : 0.5), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
        .padding(model.padding)
        .background { GradientWallpaper(preset: model.preset, paused: true) }
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }
}

/// Fenêtre « Capture stylée » : aperçu et réglages.
struct CodeSnapshotView: View {
    @Environment(SnapshotModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            Text(l: "snapshot.title").font(.title3.weight(.semibold))
            ScrollView([.horizontal, .vertical]) {
                SnapshotCard(model: model)
                    .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.06), in: .rect(cornerRadius: 10))

            HStack(spacing: 16) {
                Picker(selection: $model.preset) {
                    ForEach(GradientPreset.allCases, id: \.self) { preset in
                        Text(verbatim: L(dynamic: "wallpaper.preset.\(preset.rawValue)")).tag(preset)
                    }
                } label: { Text(l: "snapshot.background") }
                .fixedSize()
                Picker(selection: $model.themeID) {
                    ForEach(CodeTheme.all, id: \.id) { theme in
                        Text(verbatim: L(dynamic: "snapshot.theme.\(theme.id)")).tag(theme.id)
                    }
                } label: { Text(l: "snapshot.theme") }
                .fixedSize()
                Toggle(isOn: $model.showsWindow) { Text(l: "snapshot.window") }
                Toggle(isOn: $model.showsLineNumbers) { Text(l: "snapshot.lineNumbers") }
                HStack(spacing: 6) {
                    Text(l: "snapshot.padding")
                    Slider(value: $model.padding, in: 16...96).frame(width: 110)
                }
            }
            .controlSize(.small)

            HStack {
                if let status = model.status {
                    Label(status, systemImage: "checkmark.circle").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Button { dismiss() } label: { Text(l: "snapshot.close") }
                    .keyboardShortcut(.cancelAction)
                Button { model.saveImage() } label: { Text(l: "snapshot.save") }
                Button { model.copyImage() } label: { Text(l: "snapshot.copy") }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 900, height: 620)
    }
}
