import SwiftUI

/// Tracé du doigt pendant un swipe : plus épais et plus opaque vers la fin.
struct SwipeTrailView: View {
    let state: KeyboardState
    let color: Color

    /// Seule la fin du tracé est dessinée (la traîne).
    private static let visiblePoints = 90

    var body: some View {
        let points = Array(state.swipeTrail.suffix(Self.visiblePoints))
        Canvas { context, _ in
            guard points.count > 1 else { return }
            let last = Double(points.count - 1)
            for index in 1..<points.count {
                var segment = Path()
                segment.move(to: points[index - 1])
                segment.addLine(to: points[index])
                let progress = Double(index) / last
                context.stroke(
                    segment,
                    with: .color(color.opacity(0.2 + 0.6 * progress)),
                    style: StrokeStyle(lineWidth: 3 + 5 * progress, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .allowsHitTesting(false)
    }
}
