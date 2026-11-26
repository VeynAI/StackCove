import XCTest

/// Remove only the card created by this test, even if verification stopped in another app.
func removeTestCard(_ name: String, from app: XCUIApplication) {
    app.terminate()
    app.launch()
    let card = app.buttons[name]
    guard card.waitForExistence(timeout: 3),
          card.identifier.hasPrefix("card.") else { return }
    let id = card.identifier.dropFirst("card.".count)
    let menu = app.descendants(matching: .any).matching(identifier: "actions.\(id)").firstMatch
    for _ in 0..<12 where !menu.isHittable { app.swipeUp() }
    guard menu.isHittable else { return }
    menu.tap()
    let delete = app.buttons["Delete card"]
    guard delete.waitForExistence(timeout: 3) else { return }
    delete.tap()
    app.alerts.buttons["Delete"].tap()
    XCTAssertFalse(card.exists)
}
