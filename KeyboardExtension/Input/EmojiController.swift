import Foundation
import SharedKit

/// Données du panneau emoji : catalogue (chargé à la première ouverture), récents,
/// teints mémorisés et recherche par mots-clés.
@MainActor
@Observable
final class EmojiController {
    private let state: KeyboardState

    private(set) var catalog: EmojiCatalog?
    private var isLoading = false
    @ObservationIgnored private var preferences = EmojiPreferences(defaults: nil)
    @ObservationIgnored private var preferencesArePersistent = false

    /// Incrémenté à chaque changement de récents ou de teint : les vues le lisent pour se redessiner.
    private(set) var revision = 0

    /// Non nil pendant une recherche : les touches tapées vont dans la requête.
    private(set) var searchQuery: String? {
        get { state.emojiSearchQuery }
        set { state.emojiSearchQuery = newValue }
    }
    private(set) var searchResults: [Emoji] = []

    /// Emoji dont on choisit le teint (appui long).
    var tonePicker: Emoji?

    init(state: KeyboardState) {
        self.state = state
    }

    var isSearching: Bool { searchQuery != nil }

    /// Préférences dans l'App Group avec l'Accès complet, en mémoire sinon.
    func prepare() {
        let persistent = state.hasFullAccess
        guard persistent != preferencesArePersistent else { return }
        preferences = EmojiPreferences(defaults: persistent ? AppGroup.userDefaults : nil)
        preferencesArePersistent = persistent
        revision += 1
    }

    /// Décodage du JSON (~330 Ko) hors du thread principal.
    func loadIfNeeded() {
        guard catalog == nil, !isLoading else { return }
        isLoading = true
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { EmojiCatalog.bundled() }.value
            catalog = loaded
            isLoading = false
            if let query = searchQuery { updateResults(for: query) }
        }
    }

    // MARK: Récents et teints

    var recents: [String] {
        _ = revision
        return preferences.recents
    }

    func displayedValue(for emoji: Emoji) -> String {
        _ = revision
        return preferences.displayedValue(for: emoji)
    }

    func record(_ value: String) {
        preferences.record(value)
        revision += 1
    }

    func chooseTone(_ variant: String, for emoji: Emoji) {
        preferences.setVariant(variant, for: emoji)
        tonePicker = nil
        revision += 1
    }

    // MARK: Recherche

    func startSearch() {
        loadIfNeeded()
        tonePicker = nil
        searchQuery = ""
        searchResults = []
        state.panel = .keys
        state.assign(\.mode, .letters)
        state.assign(\.shift, .off)
    }

    /// Fin de la recherche : retour au panneau emoji.
    func endSearch(returnToPanel: Bool = true) {
        guard searchQuery != nil else { return }
        searchQuery = nil
        searchResults = []
        if returnToPanel { state.panel = .emoji }
    }

    func appendToSearch(_ text: String) {
        guard let query = searchQuery else { return }
        let updated = query + text
        searchQuery = updated
        updateResults(for: updated)
    }

    /// Retour arrière dans la recherche ; sur une requête vide, revient au panneau.
    func deleteInSearch() {
        guard let query = searchQuery else { return }
        if query.isEmpty {
            endSearch()
        } else {
            let updated = String(query.dropLast())
            searchQuery = updated
            updateResults(for: updated)
        }
    }

    private func updateResults(for query: String) {
        searchResults = catalog?.search(query, language: state.language) ?? []
    }
}
