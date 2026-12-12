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
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let card = try locateSmallWidget(in: home)
        let maps = home.buttons["Maps"].firstMatch
        XCTAssertTrue(maps.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(maps.frame.width, 44)
        XCTAssertLessThan(maps.frame.width, card.frame.width * 0.4)
        card.coordinate(withNormalizedOffset: .init(dx: 0.47, dy: 0.045)).press(forDuration: 0.15)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5),
                      "Releasing in the corner should follow the card link instead of running an app shortcut")
        let name = app.textFields["cardName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "CovePair")
    }

    #if targetEnvironment(simulator)
    // Opt-in fixture only. A second swap returns the system fields to their
    // original visual order without touching the shortcuts in Edit Widget.
    func testSwapExistingIconsThenRestoreOriginalTargets() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STACKCOVE_WIDGET_FIXTURE"] == "1",
                          "Requires the disposable two-action CovePair fixture.")
        continueAfterFailure = false
        let app = XCUIApplication()
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for swapped in [true, false] {
            app.launch()
            let card = app.buttons["CovePair"]
            XCTAssertTrue(card.waitForExistence(timeout: 6))
            card.tap()
            let first = app.buttons["slot.0"]
            let second = app.buttons["slot.1"]
            XCTAssertTrue(first.waitForExistence(timeout: 4))
            XCTAssertTrue(first.label.contains("Maps"))
            XCTAssertTrue(second.label.contains("Calendar"))
            XCTAssertEqual(first.frame.midX < second.frame.midX, swapped)
            first.press(forDuration: 0.65, thenDragTo: second)
            XCTAssertEqual(first.frame.midX > second.frame.midX, swapped)
            app.buttons["saveCard"].tap()
            XCTAssertTrue(first.waitForNonExistence(timeout: 5))
            XCUIDevice.shared.press(.home)
            _ = try locateSmallWidget(in: home)
            let maps = home.buttons["Maps"].firstMatch
            let calendar = home.buttons["Calendar"].firstMatch
            let wait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                maps.exists && calendar.exists && (maps.frame.midX > calendar.frame.midX) == swapped
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 20), .completed)
            try verifyWidgetLaunches(swapped: swapped)
        }
    }
    #endif

    private func verifyWidgetLaunches(swapped: Bool = false) throws {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let targets = swapped ? ["com.apple.mobilecal", "com.apple.Maps"] : ["com.apple.Maps", "com.apple.mobilecal"]
        for (column, bundleID) in zip([0.31, 0.69] as [CGFloat], targets) {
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

#if targetEnvironment(simulator)
/// Opt in only on a disposable English iPhone 14 with the 4×4 fixture from docs/quality.md.
final class FullWidgetInteractionTests: XCTestCase {
    private let app = XCUIApplication()
    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let calendar = XCUIApplication(bundleIdentifier: "com.apple.mobilecal")
    private let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STACKCOVE_FULL_GRID_FIXTURE"] == "1",
                          "Requires a prepared 16-action simulator widget.")
        continueAfterFailure = false
        app.launch()
        XCUIDevice.shared.press(.home)
        XCTAssertEqual(home.frame.size, CGSize(width: 390, height: 844))
    }

    func testFullGridKeepsBothLaunchTargetsAndItsEditGap() throws {
        for (x, y, target) in [(0.19, 0.142, files), (0.805, 0.441, calendar)] {
            try findFixture()
            point(x, y).tap()
            XCTAssertTrue(target.wait(for: .runningForeground, timeout: 18))
            XCUIDevice.shared.press(.home)
        }
        try findFixture()
        point(0.5, 0.303).tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        XCTAssertTrue(app.buttons["saveCard"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["slot.15"].exists)
    }

    func testEditFullGridViaBlankHomeScreenSpace() throws {
        try findFixture()
        // Enter edit mode away from any action, then tap a populated position.
        point(0.16, 0.82).press(forDuration: 1.2)
        let done = home.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        point(0.805, 0.441).tap()
        let first = home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Position 1'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 45))
        XCTAssertNotEqual(calendar.state, .runningForeground)
        XCTAssertNotEqual(files.state, .runningForeground)
        XCUIDevice.shared.press(.home)
        if done.waitForExistence(timeout: 2) { done.tap() }
    }

    private func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        home.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func findFixture() throws {
        for x in [0.14, 0.14, 0.88, 0.88, 0.88] {
            let elements = flatten(try home.snapshot())
            // The Home Screen supplies the widget frame in screen coordinates.
            // WidgetKit exposes each button relative to the widget's own bounds.
            if let widget = elements.first(where: {
                $0.label == "StackCove" && (15...30).contains($0.frame.minX)
                    && (55...80).contains($0.frame.minY) && $0.frame.height > 360
            }) {
                let positions = flatten(widget).filter {
                    $0.elementType == .button && !$0.label.isEmpty && $0.frame.width < 100
                }
                XCTAssertEqual(positions.count, 16)
                XCTAssertEqual(Set(positions.map(\.label)).count, 16)
                XCTAssertTrue(positions.allSatisfy { min($0.frame.width, $0.frame.height) >= 44 })
                let ordered = positions.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
                XCTAssertEqual(ordered.first?.label, "Files")
                XCTAssertEqual(ordered.last?.label, "Calendar")
                return
            }
            point(x, 0.8).press(forDuration: 0.05, thenDragTo: point(1 - x, 0.8))
        }
        XCTFail("Place the configured StackCove 4×4 at the top of a Home Screen page.")
    }

    private func flatten(_ root: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
        [root] + root.children.flatMap { flatten($0) }
    }
}
#endif
