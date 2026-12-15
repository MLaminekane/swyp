import SwiftUI
import SharedKit

/// Bibliothèque de snippets dans le clavier : toucher un snippet l'insère au curseur
/// (variables remplies). La recherche se lance depuis la barre du haut.
/// Sans Accès complet, la bibliothèque (dans l'App Group) est illisible : on l'explique.
struct SnippetPanelView: View {
    let state: KeyboardState
    let snippets: SnippetController
    let actions: KeyboardActionHandler
    let feedback: KeyFeedback
    let theme: KeyboardTheme

    var body: some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            PanelBottomBar(caption: caption, theme: theme, feedback: feedback, actions: actions)
        }
    }

    private var caption: String {
        let count = snippets.snippets.count
        guard state.hasFullAccess, count > 0 else { return "" }
        return count == 1 ? "1 snippet" : tr("\(count) snippets")
    }

    @ViewBuilder
    private var content: some View {
        if !state.hasFullAccess {
            PanelMessage(symbol: "lock.fill", text: tr("Les snippets nécessitent l'Accès complet.\nRéglages › Général › Clavier › Claviers › Swyp."), theme: theme)
        } else if snippets.snippets.isEmpty {
            PanelMessage(symbol: "text.quote", text: tr("Aucun snippet. Créez-en dans l'app Swyp\n(par ex. « ;adr » pour votre adresse)."), theme: theme)
        } else {
            GeometryReader { proxy in
                ScrollView {
                    LazyVGrid(columns: panelColumns(for: proxy.size.width), spacing: 6) {
                        ForEach(snippets.snippets) { snippet in
                            SnippetRow(snippet: snippet, theme: theme) {
                                feedback.keyDown(.space)
                                actions.insertSnippet(snippet)
                            }
                        }
                    }
                    .padding(6)
                }
            }
        }
    }
}

/// Une ligne : titre, raccourci en pastille, aperçu du contenu (variables visibles telles quelles).
private struct SnippetRow: View {
    let snippet: Snippet
    let theme: KeyboardTheme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(snippet.displayTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if !snippet.shortcut.isEmpty {
                        // Raccourci en pastille teintée : c'est ce qu'on tape pour l'appeler.
                        Text(snippet.shortcut)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.primaryKey)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(theme.primaryKey.opacity(0.16)))
                    }
                }
                Text(snippet.content)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelCardStyle(theme: theme))
        .accessibilityHint(snippet.shortcut.isEmpty ? tr("Insère le snippet") : tr("Raccourci \(snippet.shortcut)"))
    }
}
