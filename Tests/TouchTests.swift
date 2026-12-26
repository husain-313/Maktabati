import XCTest

/// Real touches: press on a word, highlight it, and find the highlight in the notebook.
final class TouchTests: XCTestCase {
    private func picture(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
    private func item(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    private func highlight(_ shot: String, at point: CGVector, drag: CGVector?) {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", shot]
        app.launch()
        XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
        sleep(12)
        let start = app.coordinate(withNormalizedOffset: point)
        if let drag { start.press(forDuration: 1, thenDragTo: app.coordinate(withNormalizedOffset: drag)) } else { start.press(forDuration: 1) }
        sleep(2)
        picture(app, shot + "-1-pressed")
        let button = item(app, "Highlight")
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no Highlight in the menu")
        button.tap()
        sleep(2)
        picture(app, shot + "-2-highlighted")
        item(app, "Back to library").tap()
        item(app, "Notebook").tap()
        sleep(2)
        picture(app, shot + "-3-notebook")
        XCTAssertFalse(item(app, "Nothing saved yet").exists, "the highlight wasn't saved")
    }

    func testPage() { highlight("touchpage", at: CGVector(dx: 0.7, dy: 0.2), drag: CGVector(dx: 0.4, dy: 0.225)) }
    func testText() { highlight("touchtext", at: CGVector(dx: 0.7, dy: 0.32), drag: nil) }
}
