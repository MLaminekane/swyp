import SwiftUI
import SharedKit

/// Bulle d'aperçu au-dessus de la lettre enfoncée (iPhone uniquement, comme iOS).
/// Formée de trois morceaux de même couleur : la bulle, un « col » et la touche.
struct KeyPreviewBubble: View {
    let key: PlacedKey
    let text: String
    let theme: KeyboardTheme
    let containerWidth: CGFloat
    /// Hauteur disponible au-dessus de la touche (jusqu'en haut de la barre).
    let maxRise: CGFloat
    let cornerRadius: CGFloat

    private let neck: CGFloat = 8

    var body: some View {
        let keyFrame = key.visualFrame
        let topWidth = keyFrame.width + 2 * min(12, keyFrame.width * 0.3)
        let rise = min(keyFrame.height + 12, maxRise)
        let x = min(max(keyFrame.midX - topWidth / 2, 1), max(1, containerWidth - topWidth - 1))
        let top = CGRect(x: x, y: keyFrame.minY - rise, width: topWidth, height: rise - neck)
        let radius = cornerRadius + 2

        ZStack(alignment: .topLeading) {
            ZStack {
                Path(roundedRect: top, cornerRadius: radius, style: .continuous).fill(theme.popup)
                Path(roundedRect: keyFrame, cornerRadius: cornerRadius, style: .continuous).fill(theme.popup)
                Path { path in
                    path.move(to: CGPoint(x: top.minX, y: top.maxY - radius))
                    path.addLine(to: CGPoint(x: top.maxX, y: top.maxY - radius))
                    path.addQuadCurve(to: CGPoint(x: keyFrame.maxX, y: keyFrame.minY + cornerRadius),
                                      control: CGPoint(x: keyFrame.maxX, y: top.maxY))
                    path.addLine(to: CGPoint(x: keyFrame.minX, y: keyFrame.minY + cornerRadius))
                    path.addQuadCurve(to: CGPoint(x: top.minX, y: top.maxY - radius),
                                      control: CGPoint(x: keyFrame.minX, y: top.maxY))
                    path.closeSubpath()
                }
                .fill(theme.popup)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)

            Text(text)
                .font(.system(size: 32))
                .foregroundStyle(theme.foreground)
                .position(x: top.midX, y: top.midY)
        }
        .allowsHitTesting(false)
    }
}
