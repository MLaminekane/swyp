import Foundation
import Observation
import SharedKit

/// Bibliothèque de snippets dans l'app : liste, création, modification, suppression.
/// Comme les autres bases partagées, le fichier n'est ouvert que le temps d'une opération :
/// le clavier peut y écrire (compteur d'utilisations) pendant que l'app est ouverte.
@MainActor
@Observable
final class SnippetsViewModel {
    private(set) var snippets: [Snippet] = []
    /// Recherche dans la liste (titre, raccourci, contenu).
    var query = ""

    var filtered: [Snippet] { SnippetSearch.search(query, in: snippets) }

    func refresh() {
        snippets = openStore()?.all() ?? []
    }

    /// Enregistre le snippet ; renvoie un message d'erreur si c'est impossible.
    func save(_ snippet: Snippet) -> String? {
        var cleaned = snippet
        cleaned.title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.shortcut = snippet.shortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = SnippetValidation.shortcutError(cleaned.shortcut, id: cleaned.id, existing: snippets) {
            return error
        }
        guard let store = openStore() else { return tr("Stockage partagé indisponible (App Group).") }
        do {
            try store.save(cleaned)
        } catch SnippetStoreError.duplicateShortcut {
            return tr("Ce raccourci est déjà utilisé.")
        } catch {
            return tr("Enregistrement impossible.")
        }
        refresh()
        return nil
    }

    func delete(_ snippet: Snippet) {
        openStore()?.delete(id: snippet.id)
        refresh()
    }

    /// Exemples proposés quand la bibliothèque est vide (raccourcis déjà pris : ignorés).
    func addExamples() {
        guard let store = openStore() else { return }
        for example in SnippetStore.examples {
            try? store.save(Snippet(title: example.title, shortcut: example.shortcut, content: example.content))
        }
        refresh()
    }

    private func openStore() -> SnippetStore? {
        guard let url = SnippetStore.sharedURL else { return nil }
        return try? SnippetStore(url: url)
    }
}
