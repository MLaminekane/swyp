import Foundation
import CryptoKit

/// Stockage clé-valeur iCloud (NSUbiquitousKeyValueStore) ; remplaçable dans les tests.
public protocol CloudKeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func string(forKey key: String) -> String?
    func double(forKey key: String) -> Double
    func set(_ value: Any?, forKey key: String)
    func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CloudKeyValueStore {}

/// Synchronisation iCloud facultative (désactivée par défaut) entre les appareils du même compte.
///
/// Le contenu est celui de la sauvegarde (`SwypBackup`) : réglages, actions IA enregistrées,
/// emojis récents, snippets et mots appris, compressé et rangé dans le stockage clé-valeur iCloud.
/// Les clés API restent dans le Keychain de l'appareil ; le presse-papiers n'est jamais envoyé.
///
/// Réception : la version iCloud est fusionnée (comme une restauration, rien n'est effacé)
/// si elle vient d'un autre appareil et n'a pas encore été appliquée. Envoi : seulement si le contenu a changé.
public struct CloudSync {
    enum CloudKey {
        static let payload = "swyp.sync.payload"
        static let date = "swyp.sync.date"
        static let device = "swyp.sync.device"
    }

    /// Préférences locales (hors « settings. » : elles ne voyagent pas elles-mêmes).
    public enum Key {
        public static let enabled = "cloud.enabled"
        static let deviceID = "cloud.deviceID"
        static let lastApplied = "cloud.lastApplied"
        static let lastHash = "cloud.lastHash"
        public static let lastSync = "cloud.lastSync"
    }

    /// Le stockage clé-valeur iCloud est limité à 1 Mo par clé et au total.
    public static let maximumBytes = 900_000
    /// Propres à chaque appareil : le fournisseur choisi dépend des clés API présentes dans son Keychain.
    static let deviceLocalKeys: Set<String> = ["settings.aiProvider", "settings.imageProvider"]
    /// Si tout ne tient pas : seuls les mots les plus utilisés partent.
    static let wordLimits: [Int?] = [nil, 20_000, 8_000, 3_000, 1_000]

    public enum SyncError: Error, Equatable, LocalizedError {
        case tooLarge(Int)
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .tooLarge(let bytes):
                tr("Données trop volumineuses pour iCloud (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))).")
            case .unreadable: tr("Les données iCloud sont illisibles.")
            }
        }
    }

    public struct Outcome: Equatable, Sendable {
        /// Ce qui a été fusionné depuis iCloud (nil : rien de nouveau).
        public var received: SwypBackup.Report?
        public var sent = false
    }

    let store: CloudKeyValueStore
    let defaults: UserDefaults

    public init(store: CloudKeyValueStore, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
    }

    public static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: Key.enabled)
    }

    /// Identifiant de cet appareil, tiré au hasard une fois (aucun identifiant matériel).
    var deviceID: String {
        if let id = defaults.string(forKey: Key.deviceID) { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: Key.deviceID)
        return id
    }

    /// Réception puis envoi de l'état fusionné.
    public func sync(lexicon: PersonalLexicon?, snippets: SnippetStore?, now: Date = Date()) throws -> Outcome {
        _ = store.synchronize()
        let received = try receive(lexicon: lexicon, snippets: snippets)
        let sent = try send(lexicon: lexicon, snippets: snippets, now: now)
        defaults.set(now.timeIntervalSince1970, forKey: Key.lastSync)
        return Outcome(received: received, sent: sent)
    }

    /// Fusionne la version iCloud si elle vient d'un autre appareil et n'a pas encore été appliquée.
    public func receive(lexicon: PersonalLexicon?, snippets: SnippetStore?) throws -> SwypBackup.Report? {
        guard let compressed = store.data(forKey: CloudKey.payload),
              let device = store.string(forKey: CloudKey.device), device != deviceID else { return nil }
        let date = store.double(forKey: CloudKey.date)
        guard date > defaults.double(forKey: Key.lastApplied) else { return nil }
        guard let payload = try? (compressed as NSData).decompressed(using: .zlib) as Data else {
            throw SyncError.unreadable
        }
        let report = try SwypBackup.restore(payload, defaults: defaults, lexicon: lexicon, snippets: snippets)
        defaults.set(date, forKey: Key.lastApplied)
        // Si rien d'autre n'existe ici, l'état local est identique : inutile de le renvoyer.
        defaults.set(Self.hash(payload), forKey: Key.lastHash)
        return report
    }

    /// Envoie l'état local s'il a changé depuis le dernier envoi ou la dernière réception.
    @discardableResult
    public func send(lexicon: PersonalLexicon?, snippets: SnippetStore?, now: Date = Date()) throws -> Bool {
        var smallest = 0
        for limit in Self.wordLimits {
            // Date fixe : le contenu ne change pas d'un export à l'autre s'il n'y a rien de neuf.
            let payload = try SwypBackup.export(defaults: defaults, lexicon: lexicon, snippets: snippets,
                                                now: Date(timeIntervalSince1970: 0), wordLimit: limit,
                                                excludedKeys: Self.deviceLocalKeys)
            let hash = Self.hash(payload)
            if hash == defaults.string(forKey: Key.lastHash) { return false }
            let compressed = try (payload as NSData).compressed(using: .zlib) as Data
            guard compressed.count <= Self.maximumBytes else {
                smallest = compressed.count
                continue
            }
            store.set(compressed, forKey: CloudKey.payload)
            store.set(now.timeIntervalSince1970, forKey: CloudKey.date)
            store.set(deviceID, forKey: CloudKey.device)
            _ = store.synchronize()
            defaults.set(hash, forKey: Key.lastHash)
            return true
        }
        throw SyncError.tooLarge(smallest)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
