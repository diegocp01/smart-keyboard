import XCTest

/// Types with the real keyboard extension in the simulator.
/// Turn the keyboard on first, see .github/workflows/build.yml.
final class KeyboardUITests: XCTestCase {
    func testTypingWithSmartKeyboard() {
        let app = XCUIApplication()
        app.launch()
        snap(app, "app")

        let field = app.descendants(matching: .any)["sample"].firstMatch
        for _ in 0..<4 where !field.isHittable { app.swipeUp() }
        field.tap()

        let proofread = app.buttons["Proofread"]
        XCTAssertTrue(proofread.waitForExistence(timeout: 20), "Smart Keyboard did not appear")
        XCTAssertTrue(app.buttons["Rewrite"].exists)
        XCTAssertTrue(app.buttons["Dictate"].exists)
        snap(app, "letters")

        let before = field.value as? String ?? ""
        for key in ["space", "t", "e", "h", "space"] { app.keys[key].firstMatch.tap() }
        snap(app, "typed")
        XCTAssertNotEqual(field.value as? String, before)
        XCTAssertTrue((field.value as? String ?? "").contains("the "), "Got: \(field.value ?? "nil")")

        app.keys["123"].firstMatch.tap()
        snap(app, "numbers")

        // Without Full Access the keyboard must explain itself, not fail silently.
        proofread.tap()
        XCTAssertTrue(app.staticTexts["Turn on Allow Full Access in Settings"].waitForExistence(timeout: 5))
        snap(app, "full-access")
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
