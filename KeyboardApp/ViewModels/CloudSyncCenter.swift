import Foundation
import Observation
import SharedKit

/// Synchro iCloud de l'app (facultative, désactivée par défaut) :
/// à l'ouverture, à la mise en arrière-plan et quand iCloud signale un changement venu d'un autre appareil.
@MainActor
@Observable
final class CloudSyncCenter {
    static let shared = CloudSyncCenter()
    /// Faux si l'app est signée sans iCloud (compte développeur gratuit) : voir Config/iCloud.yml.
    static let isAvailable = Bundle.main.object(forInfoDictionaryKey: "ICloudSyncAvailable") as? Bool ?? false

    private(set) var isEnabled: Bool
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    /// Augmente quand des réglages sont arrivés d'iCloud : l'accueil les relit.
    private(set) var revision = 0

    private let defaults = AppGroup.userDefaults
    private let store = NSUbiquitousKeyValueStore.default
    private var observer: NSObjectProtocol?

    private init() {
        isEnabled = Self.isAvailable && CloudSync.isEnabled(in: defaults)
        readLastSync()
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { _ in
            MainActor.assumeIsolated { CloudSyncCenter.shared.sync() }
        }
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: CloudSync.Key.enabled)
        lastError = nil
        if enabled { sync() }
    }

    /// Réception puis envoi. Sans effet si la synchro est désactivée.
    func sync() {
        guard isEnabled else { return }
        do {
            let outcome = try CloudSync(store: store, defaults: defaults)
                .sync(lexicon: Self.openLexicon(), snippets: Self.openSnippets())
            if outcome.received != nil { revision += 1 }
            lastError = nil
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        readLastSync()
    }

    /// Envoi seul (mise en arrière-plan) : les changements faits ici partent tout de suite.
    func send() {
        guard isEnabled else { return }
        do {
            try CloudSync(store: store, defaults: defaults)
                .send(lexicon: Self.openLexicon(), snippets: Self.openSnippets())
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func readLastSync() {
        let seconds = defaults.double(forKey: CloudSync.Key.lastSync)
        lastSync = seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
    }

    /// Bases ouvertes juste le temps de la synchro (le clavier peut écrire en même temps).
    private static func openLexicon() -> PersonalLexicon? {
        guard let url = PersonalLexicon.sharedURL else { return nil }
        return try? PersonalLexicon(url: url)
    }

    private static func openSnippets() -> SnippetStore? {
        guard let url = SnippetStore.sharedURL else { return nil }
        return try? SnippetStore(url: url)
    }
}
