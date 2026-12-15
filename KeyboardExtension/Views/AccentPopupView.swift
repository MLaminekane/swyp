import SwiftUI
import SharedKit

/// Rangée d'accents ; la case sous le doigt est surlignée.
struct AccentPopupView: View {
    let popup: AccentPopup
    let theme: KeyboardTheme
    let cornerRadius: CGFloat

    var body: some View {
        let frame = popup.frame

        HStack(spacing: 0) {
            ForEach(Array(popup.variants.enumerated()), id: \.offset) { index, variant in
                let isSelected = index == popup.selectedIndex
                Text(variant)
                    .font(.system(size: 24))
                    .foregroundStyle(isSelected ? theme.primaryForeground : theme.foreground)
                    .frame(width: popup.cellSize.width, height: popup.cellSize.height)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(theme.selection)
                        }
                    }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                .fill(theme.popup)
                .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 1)
        }
        .position(x: frame.midX, y: frame.midY)
        .allowsHitTesting(false)
    }
}
