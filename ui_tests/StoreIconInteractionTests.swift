import XCTest

final class StoreIconInteractionTests: XCTestCase {
    // Run against a prepared simulator with a single small StackCove widget, Maps then Calendar.
    func testOpenBothAppsFromExistingIcons() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STACKCOVE_WIDGET_FIXTURE"] == "1",
                          "Requires a configured iOS 27 Home Screen fixture.")
        continueAfterFailure = false
        XCUIApplication().launch()
        try verifyWidgetLaunches()
    }

    func testExistingSmallWidgetOffersFourthPosition() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STACKCOVE_WIDGET_FIXTURE"] == "1",
                          "Requires a configured iOS 27 Home Screen fixture.")
        continueAfterFailure = false
        XCUIApplication().launch()
        XCUIDevice.shared.press(.home)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let card = try locateSmallWidget(in: home)
        card.press(forDuration: 1.0)
        let edit = home.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit' AND label != 'Edit Home Screen'")).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let last = home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Position 4'")).firstMatch
        // The system editor opens with a spinner while it resolves installed actions.
        XCTAssertTrue(last.waitForExistence(timeout: 45), "The system configuration should expose Position 4")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Four configurable positions"
        capture.lifetime = .keepAlways
        add(capture)
        XCUIDevice.shared.press(.home)
    }

    func testLongPressOnIconEdgeAndEmptySlotOpensWidgetMenu() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STACKCOVE_WIDGET_FIXTURE"] == "1",
                          "Requires the configured CovePair simulator card.")
        continueAfterFailure = false
        XCUIApplication().launch()
        XCUIDevice.shared.press(.home)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let edit = home.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit' AND label != 'Edit Home Screen'")).firstMatch
        // The accessible widget frame includes the system label below the card.
        for point in [CGVector(dx: 0.25, dy: 0.22), CGVector(dx: 0.47, dy: 0.045),
                      CGVector(dx: 0.50, dy: 0.22), CGVector(dx: 0.75, dy: 0.66)] {
            let card = try locateSmallWidget(in: home)
            card.coordinate(withNormalizedOffset: point).press(forDuration: 1.0)
            XCTAssertTrue(edit.waitForExistence(timeout: 4), "Expected the widget menu at \(point)")
            XCTAssertNotEqual(XCUIApplication(bundleIdentifier: "com.apple.Maps").state, .runningForeground)
            XCTAssertNotEqual(XCUIApplication(bundleIdentifier: "com.apple.mobilecal").state, .runningForeground)
            XCUIDevice.shared.press(.home)
        }
    }

    func testBriefPressNearIconCornerOpensCard() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STACKCOVE_WIDGET_FIXTURE"] == "1",
                          "Requires the configured CovePair simulator card.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.press(.home)
        let card = try locateSmallWidget(in: XCUIApplication(bundleIdentifier: "com.apple.springboard"))
        card.coordinate(withNormalizedOffset: .init(dx: 0.47, dy: 0.045)).press(forDuration: 0.15)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5),
                      "Releasing in the corner should follow the card link instead of running an app shortcut")
        let name = app.textFields["cardName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "CovePair")
    }

    private func verifyWidgetLaunches() throws {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for (column, bundleID) in [(0.31, "com.apple.Maps"), (0.69, "com.apple.mobilecal")] {
            XCUIDevice.shared.press(.home)
            let card = try locateSmallWidget(in: home)
            if bundleID == "com.apple.Maps" {
                let capture = XCTAttachment(screenshot: card.screenshot())
                capture.name = "Existing widget icons"
                capture.lifetime = .keepAlways
                add(capture)
                let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screen.name = "Widget on wallpaper"
                screen.lifetime = .keepAlways
                add(screen)
            }
            card.coordinate(withNormalizedOffset: .init(dx: column, dy: 0.23)).tap()
            XCTAssertTrue(XCUIApplication(bundleIdentifier: bundleID).wait(for: .runningForeground, timeout: 15),
                          "Tapping the icon should open \(bundleID)")
        }
    }

    private func locateSmallWidget(in home: XCUIApplication) throws -> XCUIElement {
        let widgets = home.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["StackCove", "栈湾"]))
        let width = home.frame.width
        // Home may return to any page. Go back to the first, then inspect the following pages.
        for offset in [0.14, 0.14, 0.14, 0.88, 0.88, 0.88, 0.88, 0.88] {
            if let card = widgets.allElementsBoundByIndex.first(where: {
                let frame = $0.frame
                return frame.width > 120 && frame.width < width * 0.52 && frame.minX >= 0 && frame.maxX <= width + 1
            }) { return card }
            let start = home.coordinate(withNormalizedOffset: .init(dx: offset, dy: 0.80))
            let end = home.coordinate(withNormalizedOffset: .init(dx: 1 - offset, dy: 0.80))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        return try XCTUnwrap(nil, "Place the small StackCove widget with Maps and Calendar in its first row on a Home Screen page.")
    }
}
