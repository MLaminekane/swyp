import Foundation
import Security

/// Clés API dans le Keychain partagé entre l'app et le clavier (jamais en UserDefaults).
///
/// Groupe d'accès : `$(AppIdentifierPrefix)$(KEYCHAIN_GROUP_ID)`, lu dans la clé `KeychainAccessGroup`
/// de l'Info.plist de chaque cible (même valeur que l'entitlement `keychain-access-groups`).
/// Accessible après le premier déverrouillage, sur cet appareil uniquement (pas de synchro iCloud).
public struct APIKeyStore: Sendable {
    public enum StoreError: Error, Equatable {
        case keychain(OSStatus)
    }

    private let service: String
    private let account: String
    private let accessGroup: String?

    public init(service: String = APIKeyStore.defaultService,
                account: String = "api-key",
                accessGroup: String? = APIKeyStore.sharedAccessGroup) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
    }

    /// Suit l'identifiant de l'app : « group.X » donne « X.anthropic » (nom historique, commun à tous les fournisseurs).
    public static var defaultService: String {
        String(AppGroup.identifier.dropFirst("group.".count)) + ".anthropic"
    }

    /// Clé du fournisseur d'IA donné (une entrée du Keychain par fournisseur).
    public init(provider: AIProvider) {
        self.init(account: provider.keychainAccount)
    }

    /// Groupe du Keychain partagé, nil si l'Info.plist ne le déclare pas (tests).
    public static var sharedAccessGroup: String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KeychainAccessGroup") as? String,
              !group.isEmpty, !group.hasPrefix("$(") else { return nil }
        return group
    }

    private var baseQuery: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    public func read() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public var hasKey: Bool { read()?.isEmpty == false }

    public func save(_ key: String) throws {
        let data = Data(key.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var query = baseQuery
            query.merge(attributes) { _, new in new }
            let added = SecItemAdd(query as CFDictionary, nil)
            guard added == errSecSuccess else { throw StoreError.keychain(added) }
        } else if status != errSecSuccess {
            throw StoreError.keychain(status)
        }
    }

    public func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    /// « sk-ant-…a1b2 » : pour montrer quelle clé est enregistrée sans l'afficher.
    public static func masked(_ key: String) -> String {
        guard key.count > 12 else { return String(repeating: "•", count: key.count) }
        return key.prefix(7) + "…" + key.suffix(4)
    }
}
