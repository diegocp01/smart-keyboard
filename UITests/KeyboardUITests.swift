import XCTest

/// Sets up and uses the real keyboard in the simulator, the way a person would.
final class KeyboardUITests: XCTestCase {
    private let app = XCUIApplication()
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    func testSetUpAndUseTheKeyboard() {
        app.launch()

        // A fake key, to check that the keyboard can read it and reach OpenAI.
        let keyField = app.secureTextFields.firstMatch
        keyField.tap()
        keyField.typeText("sk-fake-key-for-tests")
        app.buttons["Save key"].tap()
        XCTAssertTrue(app.staticTexts["Key saved in this iPhone's Keychain."].waitForExistence(timeout: 30))

        app.buttons["Allow the microphone"].tap()
        let allow = springboard.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 30) { allow.tap() }
        XCTAssertTrue(app.staticTexts["Microphone allowed"].waitForExistence(timeout: 30))
        snap("app")

        turnOnKeyboard()

        app.activate()
        let field = app.descendants(matching: .any)["sample"].firstMatch
        for _ in 0..<4 where !field.isHittable { app.swipeUp() }
        // Tap the empty last line, so the cursor goes to the end.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        let proofread = app.buttons["Proofread"]
        for _ in 0..<4 where !proofread.waitForExistence(timeout: 6) {
            snap("other-keyboard")
            let next = app.buttons["Next keyboard"]
            if next.exists { next.tap() }
        }
        XCTAssertTrue(proofread.exists, "Smart Keyboard did not appear:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Rewrite"].exists)
        XCTAssertTrue(app.buttons["Voice to text"].exists)
        snap("letters")

        // Typing, with autocorrect.
        let before = field.value as? String ?? ""
        for key in ["space", "t", "e", "h", "space"] { app.keys[key].firstMatch.tap() }
        // Slow simulators report the text late, so wait for the autocorrected word.
        let typed = before + " the "
        XCTAssertTrue(waitForText(typed, in: field), "Got: \(field.value ?? "nil")")
        snap("typed")

        // Hold space and slide left: the cursor must move without typing a space.
        let space = app.keys["space"].firstMatch
        let start = space.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(forDuration: 1, thenDragTo: start.withOffset(CGVector(dx: -100, dy: 0)))
        XCTAssertEqual(field.value as? String, typed, "Moving the cursor must not change the text")
        app.keys["z"].firstMatch.tap()
        let hasLetter = expectation(for: NSPredicate(format: "value CONTAINS 'z'"), evaluatedWith: field)
        wait(for: [hasLetter], timeout: 20)
        snap("cursor-moved")
        let moved = field.value as? String ?? ""
        XCTAssertFalse(moved.hasSuffix("z"), "The cursor did not move: \(moved)")
        app.keys["delete"].firstMatch.tap()
        XCTAssertTrue(waitForText(typed, in: field), "Got: \(field.value ?? "nil")")

        app.keys["123"].firstMatch.tap()
        snap("numbers")

        // Full Access, the shared Keychain and the network all have to work to get this answer.
        proofread.tap()
        snap("working")
        XCTAssertTrue(app.staticTexts["OpenAI rejected the API key"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(field.value as? String, typed, "A failed edit must not change the text")
        snap("rejected-key")

        app.buttons["Cancel"].tap()
        app.buttons["Voice to text"].tap()
        let done = app.buttons["Done"]
        let started = done.waitForExistence(timeout: 12)
        snap("dictation")
        // Simulators on build servers may have no microphone, so only report this one.
        print("DICTATION started: \(started)")
        if started {
            sleep(3)
            done.tap()
            sleep(3)
            snap("dictation-done")
        }
    }

    /// Settings > General > Keyboard > Keyboards > Add New Keyboard
    private func turnOnKeyboard() {
        settings.launch()
        for name in ["General", "Keyboard", "Keyboards", "Add New Keyboard", "Smart Keyboard"] { openRow(name) }
        snap("settings-added")
        openRow("Smart Keyboard")
        let fullAccess = settings.switches.firstMatch
        XCTAssertTrue(fullAccess.waitForExistence(timeout: 10), settings.debugDescription)
        turnOn(fullAccess)
        let allow = settings.alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 15) { allow.tap() }
        snap("settings-on")
    }

    private func openRow(_ name: String) {
        let match = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + (name == "Add New Keyboard" ? "" : ","))
        let row = settings.cells.containing(match).firstMatch
        for _ in 0..<5 where !(row.waitForExistence(timeout: 3) && row.isHittable) { settings.swipeUp() }
        if !row.exists { snap("missing-row") }
        XCTAssertTrue(row.exists, "No row \(name)\n\(settings.debugDescription)")
        row.tap()
        sleep(1)
    }

    private func turnOn(_ toggle: XCUIElement) {
        guard toggle.value as? String != "1" else { return }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    private func waitForText(_ text: String, in field: XCUIElement) -> Bool {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)
        return XCTWaiter().wait(for: [matches], timeout: 20) == .completed
    }

    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
