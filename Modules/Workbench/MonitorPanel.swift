import SwiftUI
import AppKit
import Core
import DesignSystem
import SettingsStore
import SystemMonitor

/// Indicateurs compacts dans la barre d'outils : CPU et mémoire.
struct MonitorWidget: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MonitorModel.self) private var monitor

    @ViewState private var showDetails = false

    var body: some View {
        Button {
            showDetails.toggle()
        } label: {
            HStack(spacing: 12) {
                reading(icon: "cpu", value: percent(monitor.latest?.cpu), tint: Palette.live)
                reading(icon: "memorychip", value: percent(monitor.latest?.memoryFraction), tint: .blue)
                if let gpu = monitor.latest?.gpu {
                    reading(icon: "display", value: percent(gpu), tint: .purple)
                }
                // L'icône thermique n'apparaît que quand le Mac chauffe.
                if let thermal = monitor.latest?.thermal, thermal >= .fair {
                    Image(systemName: "thermometer.high")
                        .foregroundStyle(thermal >= .serious ? Color.red : Color.orange)
                        .imageScale(.small)
                        .help(L("monitor.thermal"))
                }
            }
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("monitor.help"))
        .popover(isPresented: $showDetails, arrowEdge: .bottom) {
            MonitorDetailView(monitor: monitor)
        }
    }

    private func reading(icon: String, value: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .imageScale(.small)
            Text(verbatim: value)
                .monospacedDigit()
        }
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int((value * 100).rounded()))%"
    }
}

/// Vue détaillée du moniteur, affichée au clic sur le widget.
struct MonitorDetailView: View {
    let monitor: MonitorModel

    var body: some View {
        let snapshot = monitor.latest
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("monitor.title"), systemImage: "chart.xyaxis.line")
                    .font(.headline)
                Spacer()
                statusLabel
            }

            if monitor.isPaused {
                Text(L("monitor.paused"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Processeur + mémoire, avec courbes.
            metricBlock(
                title: L("monitor.cpu"),
                value: percent(snapshot?.cpu),
                tint: Palette.live,
                series: monitor.history.series(\.cpu)
            )
            memoryBlock(snapshot)

            // Tuiles secondaires : GPU, ANE, thermique, pression.
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                tile(L("monitor.gpu"), icon: "display", value: percent(snapshot?.gpu), tint: .purple)
                tile(L("monitor.ane"), icon: "brain.head.profile", value: aneLabel(snapshot?.neuralEngineActive), tint: .orange)
                tile(L("monitor.thermal"), icon: "thermometer.medium", value: thermalLabel(snapshot?.thermal), tint: thermalColor(snapshot?.thermal))
                tile(L("monitor.pressure"), icon: "gauge.with.dots.needle.50percent", value: pressureLabel(snapshot?.memoryPressure), tint: pressureColor(snapshot?.memoryPressure))
            }

            // Par processus : app vs code.
            Group {
                Text(L("monitor.byProcess")).font(.subheadline.weight(.semibold))
                processRow(L("monitor.app"), usage: snapshot?.app)
                processRow(L("monitor.code"), usage: snapshot?.code)
            }

            // Jetons IA : « – » quand aucune génération n'est en cours.
            HStack {
                Label(L("monitor.tokens"), systemImage: "text.word.spacing")
                Spacer()
                Text(verbatim: snapshot?.tokensPerSecond.map { String(format: "%.1f", $0) } ?? "–")
                    .monospacedDigit()
                Text(L("monitor.tokens.unit"))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(16)
        .frame(width: 340)
    }

    private var statusLabel: some View {
        Group {
            if monitor.latest == nil {
                Text(L("monitor.waiting"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func memoryBlock(_ snapshot: MetricsSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("monitor.ram"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(verbatim: bytes(snapshot?.memoryUsed) + " / " + bytes(snapshot?.memoryTotal))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: snapshot?.memoryFraction ?? 0)
                .tint(pressureColor(snapshot?.memoryPressure))
            Sparkline(values: monitor.history.series { $0.memoryFraction }, color: .blue)
        }
    }

    private func metricBlock(title: String, value: String, tint: Color, series: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(verbatim: value).font(.title3.monospacedDigit()).foregroundStyle(tint)
            }
            Sparkline(values: series, color: tint)
        }
    }

    private func tile(_ title: String, icon: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value).font(.body.monospacedDigit()).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func processRow(_ title: String, usage: ProcessUsage?) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption.weight(.medium)).frame(width: 44, alignment: .leading)
            Text(verbatim: "\(percent(usage?.cpu))")
                .font(.caption.monospacedDigit())
                .frame(width: 42, alignment: .trailing)
            Text(verbatim: bytes(usage?.memory))
                .font(.caption.monospacedDigit())
                .frame(width: 70, alignment: .trailing)
            if let power = usage?.power {
                Text(verbatim: String(format: "%.1f W", power))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            } else {
                Text(verbatim: "–")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            Text(verbatim: "×\(usage?.processCount ?? 0)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 32, alignment: .trailing)
        }
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int((value * 100).rounded()))%"
    }

    private func bytes(_ value: UInt64?) -> String {
        guard let value else { return "–" }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    private func aneLabel(_ active: Bool?) -> String {
        switch active {
        case true: return L("monitor.ane.active")
        case false: return L("monitor.ane.inactive")
        default: return L("monitor.ane.unknown")
        }
    }

    private func thermalLabel(_ level: ThermalLevel?) -> String {
        switch level {
        case .nominal, nil: return L("monitor.thermal.nominal")
        case .fair: return L("monitor.thermal.fair")
        case .serious: return L("monitor.thermal.serious")
        case .critical: return L("monitor.thermal.critical")
        }
    }

    private func thermalColor(_ level: ThermalLevel?) -> Color {
        switch level {
        case .serious, .critical: return .red
        case .fair: return .orange
        default: return .green
        }
    }

    private func pressureLabel(_ pressure: MemoryPressure?) -> String {
        switch pressure {
        case .normal, nil: return L("monitor.pressure.normal")
        case .warning: return L("monitor.pressure.warning")
        case .critical: return L("monitor.pressure.critical")
        }
    }

    private func pressureColor(_ pressure: MemoryPressure?) -> Color {
        switch pressure {
        case .critical: return .red
        case .warning: return .orange
        default: return .green
        }
    }
}

/// Courbe minimale sans dépendance à Charts.
struct Sparkline: View {
    let values: [Double]
    var color: Color = Palette.live

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let maxValue = max(0.05, values.max() ?? 1)
            var path = Path()
            for (index, value) in values.enumerated() {
                let x = size.width * Double(index) / Double(values.count - 1)
                let y = size.height * (1 - min(1, max(0, value / maxValue)))
                if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
            var fill = path
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .color(color.opacity(0.12)))
        }
        .frame(height: 34)
    }
}
