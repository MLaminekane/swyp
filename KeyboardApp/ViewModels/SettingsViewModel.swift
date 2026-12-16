import Foundation
import Observation
import SharedKit

/// Réglages du clavier, enregistrés dans l'App Group à chaque modification.
/// Le détail des données (mots appris, presse-papiers, sauvegarde) est dans `DataViewModel`.
@MainActor
@Observable
final class SettingsViewModel {
    var settings: KeyboardSettings {
        // Avant le réaffichage, pour que les textes soient relus dans la bonne langue.
        didSet { AppLanguage.setMenus(settings.menuLanguage) }
    }
    private(set) var snippetCount = 0
    private let store: SettingsStore

    init(store: SettingsStore = SettingsStore()) {
        self.store = store
        settings = store.loadForUse()
        AppLanguage.setMenus(settings.menuLanguage)
        refreshCounts()
    }

    func save() {
        store.save(settings)
    }

    /// Relit les réglages enregistrés (après une restauration ou une remise à zéro),
    /// pour ne pas réécrire par-dessus d'anciennes valeurs gardées en mémoire.
    func reload() {
        settings = store.loadForUse()
        refreshCounts()
    }

    /// La base est ouverte juste le temps de la lecture : l'app ne garde
    /// aucun fichier du conteneur partagé ouvert pendant que le clavier écrit.
    func refreshCounts() {
        if let url = SnippetStore.sharedURL, FileManager.default.fileExists(atPath: url.path) {
            snippetCount = (try? SnippetStore(url: url))?.count() ?? 0
        } else {
            snippetCount = 0
        }
    }
}
