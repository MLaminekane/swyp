import Foundation

/// Un GIF de la grille : petite version animée pour l'aperçu, version plus nette pour la copie.
public struct GIFItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// `tinygif` (220 px de large) : léger, pour la grille.
    public let preview: URL
    /// Largeur / hauteur de l'aperçu (1 si inconnue).
    public let aspectRatio: Double
    /// `mediumgif`, sinon `gif` : ce qui est copié.
    public let share: URL

    public init(id: String, title: String, preview: URL, aspectRatio: Double, share: URL) {
        self.id = id
        self.title = title
        self.preview = preview
        self.aspectRatio = aspectRatio
        self.share = share
    }
}

/// Une page de résultats ; `next` sert à demander la suivante.
public struct GIFPage: Equatable, Sendable {
    public let items: [GIFItem]
    public let next: String?
}

public enum GIFError: Error, Equatable, LocalizedError {
    case missingKey
    case invalidKey
    case http(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingKey: tr("Ajoutez votre clé KLIPY dans l'app Swyp › GIF.")
        case .invalidKey: tr("Clé KLIPY refusée. Vérifiez-la dans l'app Swyp › GIF.")
        case .http(429): tr("Limite de KLIPY atteinte (100 requêtes par heure en mode test). Réessayez plus tard.")
        case .http(let code): tr("KLIPY ne répond pas (erreur \(code)).")
        case .invalidResponse: tr("Réponse de KLIPY illisible.")
        }
    }
}

/// GIF via KLIPY (remplaçant de Tenor, même format de réponse « v2 »).
/// Rien n'est envoyé sans action : tendances à l'ouverture du panneau GIF, recherche validée par l'utilisateur.
public enum GIFClient {
    public static let baseURL = URL(string: "https://api.klipy.com/v2/")!
    /// Entrée du Keychain partagé (jamais en UserDefaults).
    public static let keychainAccount = "api-key.klipy"
    public static let keyPage = URL(string: "https://partner.klipy.com/")!

    public static var keyStore: APIKeyStore { APIKeyStore(account: keychainAccount) }

    /// Tendances si `query` est vide, sinon recherche.
    public static func request(query: String?, key: String, position: String? = nil, limit: Int = 30,
                               locale: Locale = .current) -> URLRequest {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var components = URLComponents(url: baseURL.appendingPathComponent(trimmed.isEmpty ? "featured" : "search"),
                                       resolvingAgainstBaseURL: false)!
        let language = locale.language.languageCode?.identifier ?? "fr"
        let region = locale.region?.identifier ?? "FR"
        var items = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "locale", value: "\(language)_\(region)"),
            URLQueryItem(name: "country", value: region),
            URLQueryItem(name: "contentfilter", value: "medium"),
            // Seulement les formats utilisés : réponse bien plus légère.
            URLQueryItem(name: "media_filter", value: "tinygif,mediumgif,gif"),
        ]
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "q", value: trimmed)) }
        if let position, !position.isEmpty { items.append(URLQueryItem(name: "pos", value: position)) }
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        return request
    }

    public static func parse(_ data: Data) throws -> GIFPage {
        struct Media: Decodable {
            let url: URL
            let dims: [Int]?
        }
        struct Result: Decodable {
            let id: String
            let title: String?
            let content_description: String?
            let media_formats: [String: Media]
        }
        struct Response: Decodable {
            let results: [Result]
            let next: String?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw GIFError.invalidResponse
        }
        let items = response.results.compactMap { result -> GIFItem? in
            let formats = result.media_formats
            guard let preview = formats["tinygif"] ?? formats["mediumgif"] ?? formats["gif"],
                  let share = formats["mediumgif"] ?? formats["gif"] ?? formats["tinygif"] else { return nil }
            var ratio = 1.0
            if let dims = preview.dims, dims.count == 2, dims[0] > 0, dims[1] > 0 {
                ratio = Double(dims[0]) / Double(dims[1])
            }
            let title = result.content_description?.isEmpty == false ? result.content_description! : (result.title ?? "")
            return GIFItem(id: result.id, title: title, preview: preview.url,
                           aspectRatio: min(max(ratio, 0.5), 2.5), share: share.url)
        }
        return GIFPage(items: items, next: response.next?.isEmpty == false ? response.next : nil)
    }

    /// Code HTTP + corps → erreur. KLIPY répond 404 avec « The provided API key is invalid. ».
    public static func error(status: Int, body: Data) -> GIFError? {
        guard !(200..<300).contains(status) else { return nil }
        if status == 401 || status == 403
            || String(data: body, encoding: .utf8)?.localizedCaseInsensitiveContains("api key") == true {
            return .invalidKey
        }
        return .http(status)
    }

    public static func page(query: String?, key: String, position: String? = nil) async throws -> GIFPage {
        let (data, response) = try await URLSession.shared.data(for: request(query: query, key: key, position: position))
        if let http = response as? HTTPURLResponse, let error = error(status: http.statusCode, body: data) {
            throw error
        }
        return try parse(data)
    }
}
