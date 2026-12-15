import SwiftUI
import SharedKit

/// Éléments communs aux panneaux (presse-papiers, snippets, ✨) : même carte, même message vide,
/// même barre du bas, pour un rendu cohérent.

/// Carte touchable : fond de touche, coins arrondis, s'assombrit et rétrécit un peu à l'appui.
struct PanelCardStyle: ButtonStyle {
    let theme: KeyboardTheme
    var cornerRadius: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(configuration.isPressed ? theme.specialKey : theme.key))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Petit bouton rond d'action dans une carte (épingler, supprimer…).
struct PanelIconButton: View {
    let symbol: String
    let title: String
    let theme: KeyboardTheme
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint ?? theme.secondaryText)
                .frame(width: 26, height: 26)
                .background(Circle().fill(theme.specialKey.opacity(0.7)))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Panneau vide ou indisponible : icône dans un rond, texte centré.
struct PanelMessage: View {
    let symbol: String
    let text: String
    let theme: KeyboardTheme

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(theme.foreground.opacity(0.8))
                .frame(width: 46, height: 46)
                .background(Circle().fill(theme.key))
            Text(text)
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
    }
}

/// Barre du bas : compteur à gauche, ⌫ (répétition au maintien) à droite, comme une touche.
struct PanelBottomBar: View {
    let caption: String
    let theme: KeyboardTheme
    let feedback: KeyFeedback
    let actions: KeyboardActionHandler

    var body: some View {
        HStack {
            Text(caption)
                .font(.system(size: 13))
                .foregroundStyle(theme.secondaryText)
                .padding(.leading, 12)
            Spacer()
            Button {
                feedback.keyDown(.delete)
                actions.deleteBackward()
            } label: {
                Image(systemName: "delete.left")
                    .font(.system(size: 17))
                    .foregroundStyle(theme.foreground)
                    .frame(width: 58, height: 34)
                    .background(Capsule().fill(theme.specialKey))
                    .frame(height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel("Effacer")
            .padding(.trailing, 6)
        }
        .frame(height: 40)
    }
}

/// Deux colonnes dès que la largeur le permet (iPhone portrait compris), sinon une.
func panelColumns(for width: CGFloat) -> [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: 6), count: width >= 340 ? 2 : 1)
}
