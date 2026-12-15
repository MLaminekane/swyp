import XCTest

/// Simulateur neuf : active Swyp et l'Accès complet dans Réglages. Sans effet si c'est déjà fait.
@MainActor
final class AAEnableKeyboardUITests: XCTestCase {
    func testEnableKeyboard() {
        XCUIApplication().launch()   // installe et enregistre l'extension
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launchArguments = ["-AppleLanguages", "(en)"]
        settings.launch()
        func tap(_ label: String) -> Bool {
            let item = settings.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
            for _ in 0..<8 where !(item.exists && item.isHittable) { settings.swipeUp() }
            guard item.exists else { print("@@ABSENT \(label)\n" + settings.debugDescription + "\n@@END"); return false }
            item.tap()
            sleep(1)
            return true
        }
        guard tap("Apps"), tap("Swyp"), tap("Keyboards") else { return XCTFail("Réglages introuvables") }
        for index in 0..<2 {
            let toggle = settings.switches.element(boundBy: index)
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            if toggle.value as? String == "0" {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
                sleep(1)
                let allow = settings.alerts.buttons["Allow"]
                if allow.waitForExistence(timeout: 2) { allow.tap() }
            }
            XCTAssertEqual(toggle.value as? String, "1")
        }
        print("@@SETTINGS\n" + settings.debugDescription + "\n@@END")
    }
}
