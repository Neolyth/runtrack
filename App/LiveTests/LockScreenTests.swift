import XCTest

/// Puts a demo run on the lock screen of a simulator and pauses it from there.
final class LockScreenTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func testPauseFromTheLockScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-screen", "live"]
        app.launch()
        let result = app.staticTexts["live-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 60), "The app did not open: \(app.debugDescription)")
        expectation(for: NSPredicate(format: "label != 'starting'"), evaluatedWith: result)
        waitForExpectations(timeout: 30)
        XCTAssertEqual(result.label, "started")
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(3)
        save("27-live-island")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.2)
        sleep(1)
        save("28-live-island-open")
        XCUIDevice.shared.press(.home)
        sleep(1)

        pressLockButton()
        sleep(2)
        pressLockButton()
        sleep(3)
        save("29-live-lock")
        // iOS asks once, on the card itself, and the card's own button does nothing before that.
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
            sleep(2)
        }
        let pause = springboard.buttons["Pause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 10), "No Pause button on the lock screen: \(springboard.debugDescription)")
        guard pause.exists else { return }
        pause.tap()
        // Slow here: without GPS the app is asleep in the background and has to be woken first.
        let resume = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == 'Resume'")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 40), "Pause did not reach the app: \(springboard.debugDescription)")
        save("30-live-lock-paused")
    }

    /// Turns the screen off and on. There is no public call for this button.
    private func pressLockButton() {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
    }

    private func save(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
