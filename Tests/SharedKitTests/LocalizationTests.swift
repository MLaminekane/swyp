import Foundation
import Testing
@testable import SharedKit

struct LocalizationTests {
    private func table(_ language: String) throws -> Bundle {
        let path = try #require(AppLanguage.bundle.path(forResource: language, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }

    @Test func anglaisEmbarque() throws {
        let english = try table("en")
        for (french, expected) in ["Presse-papiers": "Clipboard", "Retour": "Back", "Corriger": "Fix", "retour": "return"] {
            #expect(english.localizedString(forKey: french, value: nil, table: nil) == expected)
        }
        #expect(english.localizedString(forKey: "undo", value: nil, table: nil) == "Undo")
        #expect(undoTitle == "Annuler" && tr("Presse-papiers") == "Presse-papiers")   // tests lancés en français
    }

    /// Les variables proposées en anglais doivent être reconnues à l'insertion.
    @Test func variablesAnglaises() throws {
        let english = try table("en")
        for token in ["{heure}", "{presse-papiers}", "{curseur}"] {
            let name = english.localizedString(forKey: token, value: nil, table: nil)
            #expect(name != token)
            #expect(SnippetRenderer.render("a" + name + "b", clipboard: "x").text != "a" + name + "b")
        }
    }
}
