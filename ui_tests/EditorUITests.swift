import XCTest

final class EditorUITests: XCTestCase {
    func testDesktopAssistantDownloadsInGuide() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.buttons["Home Screen guide"].tap()
        for name in ["StackCove Mac", "StackCove Windows"] {
            let share = app.buttons["Share download link for \(name)"]
            for _ in 0..<4 where !share.isHittable { app.swipeUp() }
            XCTAssertTrue(share.isHittable)
        }
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Desktop assistant downloads"
        capture.lifetime = .keepAlways
        add(capture)
    }

    func testDeviceIconAvailabilityMatchesSystemVersion() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let importButton = app.buttons["openIconImport"]
        if #available(iOS 27, *) {
            XCTAssertTrue(importButton.waitForExistence(timeout: 5))
            importButton.tap()
            XCTAssertEqual(app.buttons["importMacIndex"].label, "Import icon index")
            let instructions = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'StackCove Windows'"))
            XCTAssertTrue(instructions.firstMatch.exists)
            for name in ["StackCove Mac", "StackCove Windows"] {
                XCTAssertTrue(app.buttons["Share download link for \(name)"].exists)
            }
            app.buttons["Done"].tap()
            XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        } else {
            let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'requires iOS 27'"))
            XCTAssertTrue(notice.firstMatch.waitForExistence(timeout: 5))
            XCTAssertFalse(importButton.exists)
            app.buttons["newCard"].tap()
            XCTAssertTrue(app.buttons["saveCard"].waitForExistence(timeout: 5))
            XCTAssertTrue(notice.firstMatch.exists)
        }
    }

    func testSaveCardColorAndCancelAnotherColor() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let name = "Tint \(UUID().uuidString.prefix(6))"
        defer { removeTestCard(name, from: app) }
        let newCard = app.buttons["newCard"]
        XCTAssertTrue(newCard.waitForExistence(timeout: 5))
        newCard.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
        let field = app.textFields["cardName"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(name + "\n")
        let rose = app.buttons["tint.c36180"]
        for _ in 0..<3 where !rose.isHittable { app.swipeUp() }
        rose.tap()
        app.buttons["saveCard"].tap()
        app.terminate()
        app.launch()
        let card = app.buttons[name]
        for _ in 0..<12 where !card.isHittable { app.swipeUp() }
        card.tap()
        XCTAssertTrue(rose.waitForExistence(timeout: 5))
        XCTAssertTrue(rose.isSelected)
        app.buttons["tint.347ec0"].tap()
        app.buttons["Cancel"].tap()
        card.tap()
        XCTAssertTrue(rose.isSelected)
        XCTAssertFalse(app.switches["tint.clear"].exists)
    }

    func testSaveAndReopenCardWithoutTitle() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "card."))
        let existing = Set(cards.allElementsBoundByIndex.map(\.identifier))
        app.buttons["newCard"].tap()
        app.buttons["saveCard"].tap()
        XCTAssertTrue(app.buttons["newCard"].waitForExistence(timeout: 5))
        let created = try XCTUnwrap(cards.allElementsBoundByIndex.first { !existing.contains($0.identifier) })
        let id = created.identifier
        let label = created.label
        defer { removeTestCard(id, from: app) }
        XCTAssertTrue(label.hasPrefix("Untitled · "))
        app.terminate()
        app.launch()
        let saved = app.buttons[id]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        for _ in 0..<15 where !saved.isHittable { app.swipeUp() }
        saved.tap()
        let field = app.textFields["cardName"]
        XCTAssertEqual(field.value as? String, field.placeholderValue)
        let preview = app.descendants(matching: .any)["editorPreview"].firstMatch
        XCTAssertTrue(preview.exists)
        XCTAssertFalse(preview.staticTexts[label].exists)
    }

    func testCreateResizeAndReopenIndependentCard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let name = "QA \(UUID().uuidString.prefix(6))"
        defer { removeTestCard(name, from: app) }
        let newCard = app.buttons["newCard"]
        XCTAssertTrue(newCard.waitForExistence(timeout: 5))
        newCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["saveCard"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["saveCard"].isEnabled)
        app.textFields["cardName"].tap()
        app.textFields["cardName"].typeText(name + "\n")
        let preview = app.descendants(matching: .any)["editorPreview"].firstMatch
        for (size, count) in [("2×2", 4), ("4×2", 8), ("4×4", 16)] {
            app.buttons[size].tap()
            XCTAssertTrue(app.staticTexts["\(size) · \(count) positions"].exists)
            XCTAssertTrue(preview.descendants(matching: .any)["slot.\(count - 1)"].firstMatch.exists)
            XCTAssertFalse(preview.staticTexts[name].exists)
        }
        app.buttons["saveCard"].tap()
        app.terminate()
        app.launch()
        let saved = app.buttons[name]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        for _ in 0..<15 where !saved.isHittable { app.swipeUp() }
        saved.tap()
        XCTAssertTrue(app.buttons["4×4"].isSelected)
        XCTAssertEqual(app.textFields["cardName"].value as? String, name)
        app.buttons["2×2"].tap()
        app.buttons["saveCard"].tap()
        saved.tap()
        XCTAssertTrue(app.buttons["2×2"].isSelected)
    }
}
