import Foundation

/// Accès au conteneur partagé entre l'app et le clavier.
/// L'identifiant vient de la clé `AppGroupIdentifier` de l'Info.plist (rempli
/// depuis Config/Base.xcconfig) : une seule source de vérité.
public enum AppGroup {
    public static var identifier: String {
        Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? "group.com.example.swyp"
    }

    /// Sans « Accès complet », le clavier ne peut pas lire ce conteneur :
    /// il retombe alors sur les valeurs par défaut.
    public static var userDefaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }

    /// Dernière apparition du clavier avec l'Accès complet (secondes depuis 1970), écrite par le
    /// clavier, lue par l'app pour afficher « Clavier actif ». Hors préfixe « settings. » : pas sauvegardé.
    public static let keyboardLastSeenKey = "status.keyboardLastSeen"

    public static var keyboardLastSeen: Date? {
        let value = userDefaults.double(forKey: keyboardLastSeenKey)
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    public static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
}
