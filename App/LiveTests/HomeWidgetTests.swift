import XCTest

/// Adds the widget to a simulator's home screen and checks that it shows the app's data.
final class HomeWidgetTests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    func testWidgetShowsTheAppsWeek() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-screen", "widget"]
        app.launch()
        let result = app.staticTexts["widget-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 60), "The app did not open: \(app.debugDescription)")
        expectation(for: NSPredicate(format: "label != 'starting'"), evaluatedWith: result)
        waitForExpectations(timeout: 30)
        XCTAssertEqual(result.label, "saved", "The widget's data did not reach the keychain")
        XCUIDevice.shared.press(.home)
        sleep(2)

        // Hold an empty spot, then Edit > Add Widget.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
        let edit = springboard.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "No Edit button: \(springboard.debugDescription)")
        edit.tap()
        let add = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == 'Add Widget'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "No Add Widget: \(springboard.debugDescription)")
        add.tap()
        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15), "No widget gallery: \(springboard.debugDescription)")
        search.tap()
        search.typeText("RunTrack")
        sleep(3)
        save("32-widget-search")
        let found = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'RunTrack' AND elementType != %d", XCUIElement.ElementType.searchField.rawValue))
            .allElementsBoundByIndex.last { $0.isHittable && $0.frame.minY > search.frame.maxY }
        XCTAssertNotNil(found, "RunTrack is not in the widget gallery: \(springboard.debugDescription)")
        found?.tap()
        sleep(3)
        springboard.swipeLeft()  // From the small to the medium size.
        sleep(2)
        save("33-widget-gallery")
        let confirm = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "No Add Widget button: \(springboard.debugDescription)")
        confirm.tap()
        sleep(3)
        XCUIDevice.shared.press(.home)
        sleep(5)
        save("34-widget-home")
        // "of 25 km" or the plan's goal: only there when the widget could read the app's data.
        let goal = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' km' AND label CONTAINS 'of '")).firstMatch
        XCTAssertTrue(goal.waitForExistence(timeout: 20), "The widget shows no data: \(springboard.debugDescription)")
    }

    private func save(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
