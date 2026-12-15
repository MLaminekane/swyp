import SwiftUI
import SharedKit

/// Panneau emoji : grille horizontale défilante, onglets de catégories en bas,
/// appui long pour choisir le teint. Remplace les touches (même hauteur).
struct EmojiPanelView: View {
    let emoji: EmojiController
    let actions: KeyboardActionHandler
    let feedback: KeyFeedback
    let theme: KeyboardTheme
    let size: CGSize

    /// Première cellule visible (à gauche) : sert à surligner l'onglet et à sauter à une catégorie.
    @State private var position: String?

    private static let tabBarHeight: CGFloat = 40

    var body: some View {
        let cells = emoji.catalog.map(cells(from:)) ?? []
        let current = activeCategory(in: cells)

        VStack(spacing: 0) {
            if emoji.catalog != nil {
                grid(cells: cells)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            tabBar(cells: cells, current: current)
        }
        .overlay { tonePicker }
        .onAppear { emoji.loadIfNeeded() }
    }

    // MARK: Grille

    private struct Cell: Identifiable {
        let id: String
        let category: EmojiCategory
        let value: String
        let emoji: Emoji?
    }

    /// Récents puis tout le catalogue, avec le teint mémorisé pour chaque emoji.
    private func cells(from catalog: EmojiCatalog) -> [Cell] {
        var cells = emoji.recents.enumerated().map { index, value in
            Cell(id: "r\(index)", category: .recents, value: value, emoji: catalog.emoji(matching: value))
        }
        cells += catalog.emojis.map { item in
            Cell(id: "c\(item.id)", category: item.category, value: emoji.displayedValue(for: item), emoji: item)
        }
        return cells
    }

    private func grid(cells: [Cell]) -> some View {
        let gridHeight = size.height - Self.tabBarHeight
        let rowCount = max(3, Int(gridHeight / 44))
        let cellSize = gridHeight / CGFloat(rowCount)
        let rows = Array(repeating: GridItem(.fixed(cellSize), spacing: 0), count: rowCount)

        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: rows, spacing: 0) {
                ForEach(cells) { cell in
                    Text(cell.value)
                        .font(.system(size: cellSize * 0.7))
                        .frame(width: cellSize, height: cellSize)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            feedback.keyDown(.character(cell.value))
                            actions.insertEmoji(cell.value)
                        }
                        .onLongPressGesture(minimumDuration: 0.35) {
                            guard let base = cell.emoji, !base.skinTones.isEmpty else { return }
                            feedback.selectionChanged()
                            emoji.tonePicker = base
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 4)
        }
        .scrollPosition(id: $position, anchor: .leading)
    }

    private func activeCategory(in cells: [Cell]) -> EmojiCategory {
        guard let position else { return cells.first?.category ?? .smileys }
        return cells.first { $0.id == position }?.category ?? .smileys
    }

    // MARK: Onglets

    private func tabBar(cells: [Cell], current: EmojiCategory) -> some View {
        HStack(spacing: 0) {
            ForEach(EmojiCategory.allCases, id: \.self) { category in
                Button {
                    feedback.selectionChanged()
                    if let first = cells.first(where: { $0.category == category }) { position = first.id }
                } label: {
                    Image(systemName: category.symbol)
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity, minHeight: Self.tabBarHeight)
                        .foregroundStyle(category == current ? theme.foreground : theme.secondaryText)
                        .background {
                            if category == current {
                                Circle().fill(theme.specialKey).frame(width: 30, height: 30)
                            }
                        }
                }
                .accessibilityLabel(category.title)
            }
            Button {
                feedback.keyDown(.delete)
                actions.deleteBackward()
            } label: {
                Image(systemName: "delete.left")
                    .font(.system(size: 17))
                    .frame(width: 48, height: Self.tabBarHeight)
            }
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel("Effacer")
        }
        .foregroundStyle(theme.foreground)
        .buttonStyle(.plain)
    }

    // MARK: Teints

    @ViewBuilder
    private var tonePicker: some View {
        if let base = emoji.tonePicker {
            ZStack(alignment: .top) {
                // Toucher ailleurs ferme le sélecteur.
                Color.black.opacity(0.001)
                    .onTapGesture { emoji.tonePicker = nil }
                HStack(spacing: 2) {
                    ForEach([base.value] + base.skinTones, id: \.self) { variant in
                        Text(variant)
                            .font(.system(size: 32))
                            .frame(width: 46, height: 46)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                feedback.keyDown(.character(variant))
                                emoji.chooseTone(variant, for: base)
                                actions.insertEmoji(variant)
                            }
                    }
                }
                .padding(6)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(theme.popup)
                        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                }
                .padding(.top, 8)
            }
        }
    }
}
