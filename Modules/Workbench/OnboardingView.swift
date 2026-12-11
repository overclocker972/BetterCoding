import SwiftUI
import Core
import DesignSystem
import SettingsStore

/// Accueil du premier lancement : bienvenue, langage, niveau, fond d'écran, terminé.
/// Chaque choix s'applique tout de suite ; « Passer » garde les valeurs par défaut.
/// Se revoit depuis Réglages > Général.
struct OnboardingView: View {
    enum Step: Int, CaseIterable {
        case welcome, language, level, wallpaper, done
    }

    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var step: Step = .welcome
    @ViewState private var forward = true
    @ViewState private var importing = false

    private let grid = [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page(step)
                    .id(step)
                    .transition(pageTransition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 36)
            .padding(.top, 32)

            footer
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
        }
        .frame(width: 600, height: 480)
        .interactiveDismissDisabled()
    }

    // MARK: - Pages

    @ViewBuilder
    private func page(_ step: Step) -> some View {
        switch step {
        case .welcome:
            VStack(spacing: 14) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(.tint)
                    .padding(.bottom, 6)
                Text(l: "onboarding.welcome.title").font(.largeTitle.bold())
                Text(l: "onboarding.welcome.body")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            .frame(maxHeight: .infinity)

        case .language:
            question(Text(l: "onboarding.language.title"), Text(l: "onboarding.language.body")) {
                HStack(spacing: 14) {
                    ChoiceCard(icon: "terminal", title: Text(verbatim: "Python"),
                               subtitle: Text(l: "onboarding.language.python"),
                               isSelected: settings.values.preferredLanguage == .python) {
                        settings.values.preferredLanguage = .python
                    }
                    ChoiceCard(icon: "globe", title: Text(verbatim: "HTML · CSS · JS"),
                               subtitle: Text(l: "onboarding.language.web"),
                               isSelected: settings.values.preferredLanguage == .web) {
                        settings.values.preferredLanguage = .web
                    }
                }
            }

        case .level:
            question(Text(l: "onboarding.level.title"), Text(l: "onboarding.level.body")) {
                HStack(spacing: 14) {
                    levelCard(.beginner, icon: "leaf")
                    levelCard(.intermediate, icon: "figure.walk")
                    levelCard(.advanced, icon: "bolt")
                }
            }

        case .wallpaper:
            question(Text(l: "onboarding.wallpaper.title"), Text(l: "onboarding.wallpaper.body")) {
                LazyVGrid(columns: grid, spacing: 14) {
                    ForEach(GradientPreset.allCases, id: \.self) { preset in
                        WallpaperTile(title: Text(l: LocalizedStringKey("wallpaper.preset.\(preset.rawValue)")),
                                      isSelected: settings.values.wallpaperKind == .gradient
                                          && settings.values.gradientPreset == preset) {
                            GradientWallpaper(preset: preset, paused: true)
                        } action: {
                            settings.values.gradientPreset = preset
                            settings.values.wallpaperKind = .gradient
                        }
                    }
                    if let path = currentFile {
                        let kind = WallpaperFile.kind(of: path)
                        WallpaperTile(title: Text(verbatim: URL(fileURLWithPath: path)
                                          .deletingPathExtension().lastPathComponent),
                                      isSelected: true, badge: kind == .video ? "play.fill" : nil) {
                            FileThumbnail(path: path, kind: kind)
                        } action: {}
                    }
                }
                WallpaperImportButtons(importing: $importing)
            }

        case .done:
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.green)
                    .padding(.bottom, 6)
                Text(l: "onboarding.done.title").font(.largeTitle.bold())
                Text(l: "onboarding.done.body")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func question(_ title: Text, _ body: Text,
                          @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                title.font(.title.bold())
                body.foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            content()
            Spacer(minLength: 0)
        }
    }

    /// L'image ou la vidéo choisie pendant l'accueil, montrée après les dégradés.
    private var currentFile: String? {
        switch settings.values.wallpaperKind {
        case .gradient: nil
        case .image: settings.values.wallpaperImagePath.isEmpty ? nil : settings.values.wallpaperImagePath
        case .video: settings.values.wallpaperVideoPath.isEmpty ? nil : settings.values.wallpaperVideoPath
        }
    }

    private func levelCard(_ level: ExperienceLevel, icon: String) -> some View {
        ChoiceCard(icon: icon,
                   title: Text(l: LocalizedStringKey("onboarding.level.\(level.rawValue)")),
                   subtitle: Text(l: LocalizedStringKey("onboarding.level.\(level.rawValue).help")),
                   isSelected: settings.values.experienceLevel == level) {
            settings.values.experienceLevel = level
        }
    }

    // MARK: - Navigation

    private var footer: some View {
        HStack {
            if step == .welcome || step == .done {
                Color.clear.frame(width: 1, height: 1)
            } else {
                Button { go(to: step.rawValue - 1) } label: { Text(l: "onboarding.back") }
            }

            Spacer()
            HStack(spacing: 7) {
                ForEach(Step.allCases, id: \.self) { item in
                    Circle()
                        .fill(item == step ? Color.accentColor : Color.secondary.opacity(0.35))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(L("onboarding.progress \(step.rawValue + 1) \(Step.allCases.count)"))
            Spacer()

            if step != .done {
                Button { finish() } label: { Text(l: "onboarding.skip") }
                    .buttonStyle(.borderless)
            }
            Button {
                if step == .done { finish() } else { go(to: step.rawValue + 1) }
            } label: {
                Text(l: step == .done ? "onboarding.start" : "onboarding.next")
                    .frame(minWidth: 80)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func go(to index: Int) {
        guard let next = Step(rawValue: index) else { return }
        forward = index > step.rawValue
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.1)) { step = next }
    }

    private func finish() {
        settings.values.hasCompletedOnboarding = true
    }
}

/// Grande carte à choisir (langage, niveau).
private struct ChoiceCard: View {
    let icon: String
    let title: Text
    let subtitle: Text
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(height: 34)
                title.font(.headline)
                subtitle
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .top)
            .background(.quaternary.opacity(isSelected ? 0.9 : 0.5),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.1),
                                  lineWidth: isSelected ? 2.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
