import SwiftUI
import Core
import DesignSystem

/// Poignée invisible entre deux panneaux, qui sert aussi d'espacement.
/// Glisser modifie la dimension liée, toujours bornée par `range`.
struct ResizeHandle: View {
    enum Orientation { case vertical, horizontal }

    let orientation: Orientation
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// +1 : glisser vers la droite/le bas agrandit ; −1 : l'inverse.
    let direction: Double

    @ViewState private var startValue: Double?
    @ViewState private var isHovering = false

    var body: some View {
        let isVertical = orientation == .vertical
        Capsule()
            .fill(Color.white.opacity(isHovering || startValue != nil ? 0.55 : 0))
            .frame(width: isVertical ? 3 : 40, height: isVertical ? 40 : 3)
            .frame(width: isVertical ? Palette.spacing : nil, height: isVertical ? nil : Palette.spacing)
            .frame(maxWidth: isVertical ? nil : .infinity, maxHeight: isVertical ? .infinity : nil)
            .contentShape(Rectangle())
            .pointerStyle(isVertical ? .columnResize : .rowResize)
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.15), value: isHovering)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { gesture in
                        let start = startValue ?? value
                        if startValue == nil { startValue = value }
                        let delta = isVertical ? gesture.translation.width : gesture.translation.height
                        value = (start + direction * delta).clamped(to: range)
                    }
                    .onEnded { _ in startValue = nil }
            )
    }
}

private enum Palette {
    static let spacing: CGFloat = 10
}

/// Poignée entre le code et l'aperçu : modifie une **fraction** de la largeur totale.
struct FractionResizeHandle: View {
    @Binding var fraction: Double
    let totalWidth: Double
    let range: ClosedRange<Double>

    var body: some View {
        ResizeHandle(
            orientation: .vertical,
            value: Binding(
                get: { fraction * max(totalWidth, 1) },
                set: { fraction = ($0 / max(totalWidth, 1)).clamped(to: range) }
            ),
            range: (range.lowerBound * totalWidth)...(range.upperBound * max(totalWidth, 1)),
            direction: 1
        )
    }
}
