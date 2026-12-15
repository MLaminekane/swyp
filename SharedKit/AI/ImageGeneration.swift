import UIKit
import ImageIO
import UniformTypeIdentifiers

public enum ImageProvider: String, CaseIterable, Sendable {
    case openAI = "OpenAI", gemini = "Gemini"

    public var store: APIKeyStore {
        switch self {
        case .openAI: APIKeyStore(provider: .openai)
        case .gemini: APIKeyStore(account: "gemini-image")
        }
    }
}

public enum PictureShape: String, CaseIterable, Sendable {
    case square = "Carré", portrait = "Portrait", landscape = "Paysage"

    public var title: String {
        switch self {
        case .square: tr("Carré")
        case .portrait: tr("Portrait")
        case .landscape: tr("Paysage")
        }
    }
    var size: String {
        switch self { case .square: "1024x1024"; case .portrait: "1024x1536"; case .landscape: "1536x1024" }
    }
    var ratio: String {
        switch self { case .square: "1:1"; case .portrait: "2:3"; case .landscape: "3:2" }
    }
}

public enum PictureStyle: String, CaseIterable, Sendable {
    case auto = "Libre", photo = "Photo", drawing = "Dessin", watercolor = "Aquarelle"

    public var title: String {
        switch self {
        case .auto: tr("Libre")
        case .photo: tr("Photo")
        case .drawing: tr("Dessin")
        case .watercolor: tr("Aquarelle")
        }
    }
}

// Les deux services ont une URL fixe. Une redirection ne doit pas transmettre la clé.
private final class PictureTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct PictureRequest: Sendable {
    let prompt: String
    let style: PictureStyle
    let shape: PictureShape
    let source: Data?

    enum Failure: LocalizedError {
        case invalid, status(Int)
        var errorDescription: String? {
            switch self {
            case .invalid: tr("Aucune image utilisable. Essaie une autre description.")
            case .status(401), .status(403): tr("Vérifie la clé et l’accès au modèle dans ton compte.")
            case .status(429), .status(402): tr("Quota ou limite atteint. Vérifie ton crédit API.")
            case .status(400): tr("Demande refusée. Vérifie la description, la clé et le modèle.")
            case .status(let code): tr("Service indisponible (\(code)). Réessaie plus tard.")
            }
        }
    }

    func request(_ provider: ImageProvider, key: String) throws -> URLRequest {
        let text = style == .auto ? prompt : prompt + "\nStyle visuel demandé — " + style.rawValue
        let mime = source?.first == 0x89 ? "image/png" : "image/jpeg"
        var request: URLRequest
        switch provider {
        case .openAI:
            let path = source == nil ? "generations" : "edits"
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/images/\(path)")!)
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            let fields = ["model": "gpt-image-2.5-flare", "prompt": text, "size": shape.size, "output_format": "jpeg"]
            if let source {
                let boundary = UUID().uuidString
                request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
                var body = Data()
                for (name, value) in fields {
                    body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
                }
                let ext = mime == "image/png" ? "png" : "jpg"
                body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"image[]\"; filename=\"image.\(ext)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8)
                body.append(source)
                body.append(contentsOf: "\r\n--\(boundary)--\r\n".utf8)
                request.httpBody = body
            } else {
                request.httpBody = try JSONSerialization.data(withJSONObject: fields)
            }
        case .gemini:
            request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-image:generateContent")!)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            var parts: [[String: Any]] = [["text": text]]
            if let source {
                parts.append(["inlineData": ["mimeType": mime, "data": source.base64EncodedString()]])
            }
            let payload: [String: Any] = [
                "contents": [["role": "user", "parts": parts]],
                "generationConfig": ["responseModalities": ["IMAGE"], "imageConfig": ["aspectRatio": shape.ratio]]
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        }
        if request.value(forHTTPHeaderField: "Content-Type") == nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 150
        return request
    }

    static func decode(_ data: Data, provider: ImageProvider, status: Int) throws -> Data {
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        struct Response: Decodable {
            struct Item: Decodable { let b64_json: String }
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable {
                        struct Inline: Decodable { let data: String }
                        let inlineData: Inline?
                        let thought: Bool?
                    }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let data: [Item]?
            let candidates: [Candidate]?
        }
        let json = try? JSONDecoder().decode(Response.self, from: data)
        let encoded = provider == .openAI ? json?.data?.first?.b64_json :
            json?.candidates?.first?.content?.parts?.last(where: { $0.thought != true && $0.inlineData != nil })?.inlineData?.data
        guard let encoded, encoded.utf8.count <= 12_000_000, let bytes = Data(base64Encoded: encoded),
              let image = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(image) as String?, [UTType.jpeg.identifier, UTType.png.identifier].contains(type)
        else { throw Failure.invalid }
        return bytes
    }

    func send(_ provider: ImageProvider, key: String) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: PictureTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (url, response) = try await session.download(for: request(provider, key: key))
        guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 14_000_000 else { throw Failure.invalid }
        return try Self.decode(Data(contentsOf: url, options: .mappedIfSafe), provider: provider, status: http.statusCode)
    }
}

@MainActor @Observable
public final class PictureStudio {
    public let provider: ImageProvider
    public var prompt = ""
    public var shape = PictureShape.square
    public var style = PictureStyle.auto
    public private(set) var preview: UIImage?
    public private(set) var editing = false
    public private(set) var running = false
    public private(set) var copied = false
    public private(set) var error: String?
    public let configured: Bool
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var last: PictureRequest?
    @ObservationIgnored private var result: Data?
    @ObservationIgnored private let generate: @Sendable (PictureRequest) async throws -> Data

    public convenience init(provider: ImageProvider) {
        self.init(provider: provider, configured: provider.store.hasKey) { input in
            guard let key = provider.store.read(), !key.isEmpty else { throw PictureRequest.Failure.status(401) }
            return try await input.send(provider, key: key)
        }
    }

    init(provider: ImageProvider, configured: Bool, generate: @escaping @Sendable (PictureRequest) async throws -> Data) {
        self.provider = provider
        self.configured = configured
        self.generate = generate
    }

    public var ready: Bool {
        configured && !running && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && prompt.count <= 4000
    }

    public func submit() {
        guard ready else { return }
        start(PictureRequest(prompt: prompt, style: style, shape: shape, source: editing ? result : nil))
    }

    public func regenerate() {
        if let last { start(last) }
    }

    private func start(_ input: PictureRequest) {
        guard !running else { return }
        running = true
        copied = false
        error = nil
        task = Task { [weak self, generate] in
            do {
                try Task.checkCancellation()
                let bytes = try await generate(input)
                guard !Task.isCancelled, let self else { return }
                guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
                      let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 512
                      ] as CFDictionary) else { throw PictureRequest.Failure.invalid }
                self.preview = UIImage(cgImage: thumb)
                self.result = bytes
                self.last = input
                self.editing = false
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = error.localizedDescription
            }
            self?.running = false
        }
    }

    public func cancel() {
        task?.cancel()
        running = false
    }

    public func edit() {
        guard !running, result != nil else { return }
        error = nil
        editing = true
        prompt = ""
        style = .auto
    }

    public func back() {
        cancel()
        error = nil
        if editing {
            editing = false
            prompt = last?.prompt ?? ""
            style = last?.style ?? .auto
            shape = last?.shape ?? .square
        } else {
            preview = nil
            result = nil
            last = nil
            prompt = ""
            copied = false
        }
    }

    public func copy() {
        guard let result else { return }
        let type = result.first == 0x89 ? UTType.png : UTType.jpeg
        UIPasteboard.general.setItems([[type.identifier: result]], options: [.localOnly: true])
        copied = true
    }

    public var fullImage: UIImage? { result.flatMap { UIImage(data: $0) } }
}
