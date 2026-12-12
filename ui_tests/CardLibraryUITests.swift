import XCTest

final class CardLibraryUITests: XCTestCase {
    private func appInEnglish() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["newCard"].waitForExistence(timeout: 8))
        return app
    }

    func testExchangeEmptyPositionsByTapAndDragThenPersist() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("Requires iOS 27 positions.") }
        let app = appInEnglish()
        let name = "Order \(UUID().uuidString.prefix(6))"
        addTeardownBlock { removeTestCard(name, from: app) }
        app.buttons["newCard"].tap()
        let field = app.textFields["cardName"]
        field.tap()
        field.typeText(name + "\n")
        let first = app.buttons["slot.0"]
        let last = app.buttons["slot.7"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThan(first.frame.midX, last.frame.midX)
        first.tap()
        XCTAssertTrue(first.isSelected)
        last.tap()
        XCTAssertGreaterThan(first.frame.midX, last.frame.midX)
        app.buttons["undoSwap"].tap()
        XCTAssertLessThan(first.frame.midX, last.frame.midX)
        first.press(forDuration: 0.6, thenDragTo: field)
        XCTAssertLessThan(first.frame.midX, last.frame.midX)
        first.press(forDuration: 0.7, thenDragTo: last)
        XCTAssertTrue(app.buttons["resetOrder"].waitForExistence(timeout: 4))
        XCTAssertGreaterThan(first.frame.midX, last.frame.midX)
        app.buttons["saveCard"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5))
        app.buttons[name].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(first.frame.midY, last.frame.midY)
        app.buttons["resetOrder"].tap()
        XCTAssertLessThan(first.frame.midY, last.frame.midY)
    }

    func testListReorderIsStillVisibleAfterRelaunch() {
        let app = appInEnglish()
        let names = ["A", "B"].map { $0 + UUID().uuidString.prefix(6) }
        addTeardownBlock { for name in names { removeTestCard(name, from: app) } }
        for name in names {
            app.buttons["newCard"].tap()
            let field = app.textFields["cardName"]
            field.tap()
            field.typeText(name + "\n")
            app.buttons["saveCard"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 4))
        }
        app.buttons["libraryMenu"].tap()
        app.buttons["Card list"].tap()
        let reorder = app.buttons["reorderCards"]
        XCTAssertTrue(reorder.waitForExistence(timeout: 6))
        reorder.tap()
        let handles = names.map { name in
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] 'reorder'", name)).firstMatch
        }
        for _ in 0..<12 where !handles[1].isHittable { app.swipeUp() }
        XCTAssertTrue(handles[0].isHittable && handles[1].isHittable)
        XCTAssertLessThan(handles[0].frame.midY, handles[1].frame.midY)
        // Cross the row midpoint and hold long enough for native list reordering.
        let start = handles[1].coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let target = handles[0].coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.65, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.45)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            handles[1].exists && handles[0].exists && handles[1].frame.midY < handles[0].frame.midY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed)
        app.buttons["closeCardList"].tap()
        app.terminate()
        app.launch()
        let first = app.buttons[names[0]], second = app.buttons[names[1]]
        for _ in 0..<12 where !first.isHittable { app.swipeUp() }
        XCTAssertTrue(first.isHittable && second.isHittable)
        XCTAssertLessThan(second.frame.midY, first.frame.midY)
    }

    func testSearchCopyAndUndoDeletionUseSameCardID() {
        let app = appInEnglish()
        let name = "Find \(UUID().uuidString.prefix(6))"
        let other = "Keep \(UUID().uuidString.prefix(6))"
        addTeardownBlock {
            removeTestCard(name, from: app)
            removeTestCard(other, from: app)
        }
        let field = app.textFields["cardName"]
        // Keep another card in the library so deleting a search result doesn't
        // dismiss the native search UI and reveal the toolbar by accident.
        for label in [other, name] {
            app.buttons["newCard"].tap()
            field.tap()
            field.typeText(label + "\n")
            app.buttons["saveCard"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        }
        let card = app.buttons[name]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let id = card.identifier
        let menu = app.descendants(matching: .any)["actions.\(id.dropFirst("card.".count))"].firstMatch
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("unmatched-" + name)
        XCTAssertTrue(card.waitForNonExistence(timeout: 4))
        search.buttons.firstMatch.tap()
        search.typeText(name.lowercased() + "\n")
        XCTAssertTrue(card.waitForExistence(timeout: 4))
        menu.tap()
        app.buttons["Duplicate layout"].tap()
        XCTAssertEqual(field.value as? String, "\(name) copy")
        app.buttons["Cancel"].tap()
        menu.tap()
        app.buttons["Delete card"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 4))
        let undo = app.buttons["undoFilteredDeletion"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons[other].exists)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(card.identifier, id)
    }
}
