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

    private func page(_ app: XCUIApplication) -> Int {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Page ' AND label CONTAINS ' of 12'")).firstMatch
        return Int(e.label.dropFirst(5).prefix { $0.isNumber }) ?? 0
    }

    /// Goes on through the book, waits, and checks nothing pulls it back.
    private func forward(_ shot: String, _ step: (XCUIApplication) -> Void) {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", shot]
        app.launch()
        XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
        sleep(5)
        var seen = [page(app)]
        for _ in 0..<5 {
            step(app)
            sleep(1)
            let now = page(app)
            sleep(3)
            XCTAssertEqual(page(app), now, "pulled back after \(seen)")
            seen.append(now)
        }
        print("PAGES", seen)
        picture(app, shot + "-moved")
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertGreaterThan(seen.last ?? 0, seen[0])
    }

    func testTapPages() { forward("flippage") { $0.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap() } }
    func testTapText() { forward("fliptext") { $0.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap() } }
    /// Pictures of the sheet half way over, going on and going back.
    func testSheet() {
        for shot in ["flipfreeze", "fliptextfreeze"] {
            let app = XCUIApplication()
            app.launchArguments = ["-shot", shot]
            app.launch()
            XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
            sleep(5)
            app.swipeRight(); sleep(1)
            picture(app, shot + "-1-on")
            app.swipeRight(); sleep(1)
            app.swipeLeft(); sleep(1)
            picture(app, shot + "-2-back")
        }
    }
    // The samples are Arabic: the next page comes in from the left, so the finger goes right.
    func testFlipPages() { forward("flippage") { $0.swipeRight() } }
    func testFlipText() { forward("fliptext") { $0.swipeRight() } }
    func testFlipTextBack() {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", "fliptextback"]
        app.launch()
        XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
        sleep(5)
        func here() -> String { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Page ' AND label CONTAINS ' of 12'")).firstMatch.label }
        // The chapter jumped to starts the page, right under the clock.
        func heading() -> CGFloat {
            app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "الفصل رقم 4")).firstMatch.frame.minY
        }
        let first = here(), began = heading()
        picture(app, "flip-0-start")
        XCTAssertGreaterThan(began, 40)
        XCTAssertLessThan(began, 150)
        for _ in 0..<3 { app.swipeRight(); sleep(1) }
        picture(app, "flip-forward")
        let far = here()
        for _ in 0..<3 { app.swipeLeft(); sleep(1) }
        picture(app, "flip-back")
        print("PAGES", first, "|", far, "|", here())
        XCTAssertNotEqual(far, first)
        XCTAssertEqual(here(), first)
        XCTAssertEqual(heading(), began, accuracy: 1)
    }

    func testFlipHighlight() { highlight("flippage", at: CGVector(dx: 0.6, dy: 0.45), drag: CGVector(dx: 0.4, dy: 0.5)) }
    func testFlipTrim() { highlight("fliptrim", at: CGVector(dx: 0.6, dy: 0.45), drag: CGVector(dx: 0.4, dy: 0.5)) }

    /// Two jumps through the contents, then back to where the reading was.
    func testContents() {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", "flippage"]
        app.launch()
        XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
        sleep(5)
        let first = page(app)
        for n in [5, 9] {
            // A jump hides the bars.
            if !item(app, "Bookmark").exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(1) }
            item(app, "Contents, bookmarks and highlights").tap()
            app.buttons["Contents"].firstMatch.tap()
            sleep(1)
            picture(app, "contents-\(n)")
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "الفصل رقم \(n)")).firstMatch.tap()
            sleep(2)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(1)
            XCTAssertEqual(page(app), n)
        }
        picture(app, "contents-jumped")
        item(app, "Back to my place").tap()
        sleep(2)
        XCTAssertEqual(page(app), first)
    }
    /// The real thing: downloads the newest release from GitHub.
    func testUpdate() {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", "settings"]
        app.launch()
        let button = app.buttons["Update"].firstMatch
        for _ in 0..<6 where !(button.waitForExistence(timeout: 5) && button.isHittable) { app.swipeUp() }
        button.tap()
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'is saved in Files'")).firstMatch
        let done = saved.waitForExistence(timeout: 90)
        if !done { picture(app, "update-failed") }
        XCTAssertTrue(done, "nothing was downloaded")
        sleep(3)
        picture(app, "update")
    }
    /// Highlighting in the text has to work every time, wherever the finger lands.
    func testTextEveryTime() {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", "touchtext"]
        app.launch()
        XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
        sleep(5)
        for (n, y) in [0.21, 0.27, 0.32, 0.38, 0.44, 0.5, 0.56, 0.62].enumerated() {
            app.coordinate(withNormalizedOffset: CGVector(dx: n % 2 == 0 ? 0.7 : 0.45, dy: y)).press(forDuration: 0.8)
            let button = item(app, "Highlight")
            let there = button.waitForExistence(timeout: 5)
            if !there { picture(app, "press-\(n)-missed") }
            XCTAssertTrue(there, "press \(n) gave no menu")
            if there { button.tap() }
            sleep(1)
        }
        picture(app, "press-all")
    }
    /// With the bars hidden there is still a way back to the library.
    func testWayOut() {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", "resume"]
        app.launch()
        XCTAssertTrue(item(app, "Back to library").waitForExistence(timeout: 60))
        sleep(8)
        XCTAssertFalse(item(app, "Bookmark").isHittable, "the bars should be hidden here")
        picture(app, "way-out")
        item(app, "Back to library").tap()
        sleep(2)
        XCTAssertTrue(item(app, "Add a new book").exists, "didn't get back to the library")
    }

    /// One word, pressed without moving, has to stay selected.
    func testPageOneWord() {
        let app = XCUIApplication()
        app.launchArguments = ["-shot", "flippage"]
        app.launch()
        XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
        sleep(12)
        for (n, time) in [0.4, 0.5, 0.7, 1.0].enumerated() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35 + Double(n) * 0.06)).press(forDuration: time)
            sleep(2)
            picture(app, "one-word-\(n)")
            let button = item(app, "Highlight")
            XCTAssertTrue(button.exists, "a press of \(time) s kept nothing selected")
            if button.exists { button.tap() }
            sleep(1)
        }
    }

    /// Ask Claude, leave the app with the share menu open, come back, and go on reading.
    func testAskAndReturn() {
        for shot in ["flippage", "fliptext"] {
            let app = XCUIApplication()
            app.launchArguments = ["-shot", shot]
            app.launch()
            XCTAssertTrue(item(app, "Bookmark").waitForExistence(timeout: 60))
            sleep(12)
            // One printed page can fill several screens of text, so the share of the book read counts too.
            func share() -> Int { Int(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Page ' AND label CONTAINS ' of 12'")).firstMatch.label.components(separatedBy: " · ").last?.prefix { $0.isNumber } ?? "") ?? -1 }
            let first = share()
            XCTAssertGreaterThanOrEqual(first, 0)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45)).press(forDuration: 0.8)
            sleep(2)
            for more in ["Forward", "Show more items", "Next"] where !item(app, "Ask Claude").exists {
                let b = item(app, more)
                if b.exists { b.tap(); sleep(1) }
            }
            picture(app, shot + "-ask-1-menu")
            XCTAssertTrue(item(app, "Ask Claude").exists, "no Ask Claude in the menu")
            item(app, "Ask Claude").tap()
            sleep(3)
            picture(app, shot + "-ask-2-share")
            XCUIDevice.shared.press(.home)
            sleep(3)
            app.activate()
            sleep(3)
            picture(app, shot + "-ask-3-back")
            let close = app.buttons["Close"].firstMatch
            if close.exists { close.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
            sleep(2)
            app.swipeRight()
            sleep(2)
            if !item(app, "Bookmark").exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(1) }
            picture(app, shot + "-ask-4-turned")
            XCTAssertGreaterThan(share(), first, "the page doesn't turn after coming back")
        }
    }
    func testText() { highlight("touchtext", at: CGVector(dx: 0.7, dy: 0.32), drag: nil) }
}
