import Testing
import Foundation
@testable import SharedKit

/// Client KLIPY : requêtes et lecture des réponses (format Tenor v2).
struct GIFTests {
    private let french = Locale(identifier: "fr_FR")

    @Test func tendancesSansRecherche() throws {
        let request = GIFClient.request(query: "  ", key: "k", locale: french)
        let url = try #require(request.url)
        #expect(url.path == "/v2/featured")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "key", value: "k")))
        #expect(items.contains(URLQueryItem(name: "locale", value: "fr_FR")))
        #expect(!items.contains { $0.name == "q" })
    }

    @Test func rechercheAvecPosition() throws {
        let request = GIFClient.request(query: "chat content", key: "k", position: "abc", locale: french)
        let url = try #require(request.url)
        #expect(url.path == "/v2/search")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "q", value: "chat content")))
        #expect(items.contains(URLQueryItem(name: "pos", value: "abc")))
    }

    @Test func lectureDesResultats() throws {
        let json = """
        {"results":[
          {"id":"1","title":"Chat","content_description":"Un chat qui danse",
           "media_formats":{"tinygif":{"url":"https://x/t.gif","dims":[220,110],"size":1},
                            "mediumgif":{"url":"https://x/m.gif","dims":[480,240],"size":2}}},
          {"id":"2","title":"Sans format","media_formats":{}},
          {"id":"3","title":"Gif seul","media_formats":{"gif":{"url":"https://x/g.gif","dims":[100,400]}}}
        ],"next":"p2"}
        """
        let page = try GIFClient.parse(Data(json.utf8))
        #expect(page.next == "p2")
        #expect(page.items.map(\.id) == ["1", "3"])
        #expect(page.items[0].title == "Un chat qui danse")
        #expect(page.items[0].preview.absoluteString == "https://x/t.gif")
        #expect(page.items[0].share.absoluteString == "https://x/m.gif")
        #expect(page.items[0].aspectRatio == 2)
        #expect(page.items[1].aspectRatio == 0.5)   // 0,25 ramené au minimum
    }

    @Test func erreurs() {
        let invalid = Data(#"{"result":false,"errors":{"message":["The provided API key is invalid."]}}"#.utf8)
        #expect(GIFClient.error(status: 404, body: invalid) == .invalidKey)
        #expect(GIFClient.error(status: 429, body: Data()) == .http(429))
        #expect(GIFClient.error(status: 200, body: Data()) == nil)
        #expect(throws: GIFError.invalidResponse) { try GIFClient.parse(Data("nope".utf8)) }
    }
}
