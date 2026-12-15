import XCTest

/// iPhone en portrait, Swyp actif avec tous les raccourcis visibles.
/// Le champ Essai est local et vide à chaque lancement. Ne jamais valider une demande IA.
@MainActor
final class KeyboardButtonsUITests: XCTestCase {
    private let app = XCUIApplication()

    /// Les noms sont en français ci-dessous ; le simulateur peut être en anglais.
    private func localized(_ name: String) -> String {
        Bundle(for: Self.self).localizedString(forKey: name, value: name, table: nil)
    }

    private func focusField() {
        continueAfterFailure = false
        app.launch()
        let field = app.textFields[localized("Tape ici pour essayer Swyp")]
        for _ in 0..<6 where !field.isHittable { app.swipeUp() }
        field.tap()
        let tools = app.buttons["swyp.tools"]
        // Un autre clavier peut s'ouvrir d'abord : 🌐 jusqu'à Swyp.
        for _ in 0..<4 where !tools.waitForExistence(timeout: 3) {
            // iOS n'expose pas cette touche au test : on vise sa place, en bas à gauche.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.106, dy: 0.953)).tap()
        }
        if !tools.exists { print("CLAVIER", app.debugDescription) }
        XCTAssertTrue(tools.exists)
        for _ in 0..<2 where !tools.isHittable {
            field.tap()
            sleep(1)
        }
        XCTAssertTrue(tools.isHittable)
    }

    @discardableResult
    private func button(_ name: String) -> XCUIElement {
        let element = app.buttons[localized(name)].firstMatch
        if !element.exists { XCTAssertTrue(element.waitForExistence(timeout: 3), "Bouton absent — " + name) }
        return element
    }

    private func tap(_ name: String) { button(name).tap() }

    private func nearEdge(_ name: String, _ x: CGFloat, _ y: CGFloat) {
        button(name).coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    func testCodePrompts() {
        focusField()
        tap("swyp.ai")
        tap("Outils")
        for name in ["Écrire du code", "Déboguer", "Expliquer", "Refactoriser", "Écrire des tests", "Demander…"] {
            tap(name)
            nearEdge("Annuler la demande", 0.16, 0.26)
            button("Écrire du code")
        }
        tap("Texte")
        tap("Demander…")
        nearEdge("Annuler la demande", 0.85, 0.77)
        tap("Retour au clavier")
        button("swyp.tools")
    }

    func testEditor() {
        focusField()
        for x in [0.5, 0.16, 0.85] {
            tap("swyp.tools")
            tap("Mode développeur")
            nearEdge("Fermer l'éditeur", x, x == 0.5 ? 0.5 : 0.72)
            button("swyp.tools")
        }
    }

    func testTools() {
        focusField()
        tap("swyp.tools")
        tap("Fermer les outils")
        for name in ["Emojis", "Snippets", "Presse-papiers", "GIF", "Actions IA"] {
            tap("swyp.tools")
            tap(name)
            switch name {
            case "Emojis":
                tap("Rechercher des emojis")
                tap("Fermer la recherche")
            case "Snippets":
                if app.buttons[localized("Rechercher des snippets")].exists {
                    tap("Rechercher des snippets")
                    tap("Fermer la recherche")
                }
            case "Presse-papiers":
                tap("Rechercher")
                tap("Annuler")
            case "GIF":
                tap("Rechercher sur KLIPY")
                tap("Annuler la recherche")
            case "Actions IA":
                tap("Style et langues")
                tap("Retour")
                tap("Traduire en direct")
                tap("Fermer la traduction")
            default: break
            }
            tap("Retour au clavier")
            button("swyp.tools")
        }
    }
}
