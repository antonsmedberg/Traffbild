import XCTest

/// A session run on Skjut by hand, from Starta serie to Avsluta session and its summary, and
/// found in Sessioner
/// (`-demo`: an in-memory store with the demo sessions, and the demo card on the board).
final class ShootFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testTappedSessionIsListed() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        app.launch()
        let tab = app.tabBars.buttons["Skjut"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "no Skjut tab")
        tab.tap()
        let board = app.descendants(matching: .any)["Tavla"]
        XCTAssertTrue(board.waitForExistence(timeout: 10), "no board")

        // The board takes a moment to load; until then a tap does nothing. Once the demo
        // card's hole 1, at (-20.1, 18.56) mm, opens its check, the board has loaded.
        let done = app.buttons["Klar"]
        let holeOne = board.coordinate(withNormalizedOffset: CGVector(dx: 0.5 - 20.1 / 271.95, dy: 0.5 - 18.56 / 271.95))
        for _ in 0..<5 where !done.exists {
            holeOne.tap()
            _ = done.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(done.exists, "the board did not load")
        done.tap()
        // The demo card is in no session yet: there is none to end.
        XCTAssertFalse(app.buttons["Avsluta session"].exists, "Avsluta session shows with no session to end")

        let start = app.buttons["Starta serie"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "no Starta serie")
        start.tap()
        XCTAssertTrue(app.buttons["Avsluta serie"].waitForExistence(timeout: 5), "the series did not start")
        // Five holes about 27 mm apart, each well clear of the others.
        let spots = [(0.5, 0.5), (0.6, 0.5), (0.4, 0.5), (0.5, 0.6), (0.5, 0.4)]
        for (n, spot) in spots.enumerated() {
            board.coordinate(withNormalizedOffset: CGVector(dx: spot.0, dy: spot.1)).tap()
            let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", "\(n + 1) skott"), object: board)
            XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 5), .completed, "hole \(n + 1) did not go on the card")
        }
        XCTAssertTrue(start.waitForExistence(timeout: 5), "the full card did not end the series")
        // At rest the page ends above the controls: none of its text lies under them.
        let controls = app.buttons["Serien"].frame.minY
        for text in app.scrollViews.firstMatch.staticTexts.allElementsBoundByIndex where text.frame.maxY > controls {
            XCTFail("\"\(text.label)\" lies under the controls, down to \(text.frame.maxY) pt; they start at \(controls) pt")
        }
        // The series card opens just as tall as its five rows, not half the screen.
        app.buttons["Serien"].tap()
        let close = app.buttons["Stäng"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the series card did not open")
        // It grows out of the series button for a moment.
        Thread.sleep(forTimeInterval: 1)
        XCTAssertGreaterThan(close.frame.minY, app.frame.height * 0.55, "the series card opened taller than its rows")
        close.tap()

        let end = app.buttons["Avsluta session"]
        XCTAssertTrue(end.exists, "no Avsluta session for the session under way")
        end.tap()
        // The session summed up, then put away.
        let putAway = app.buttons["Klar"]
        XCTAssertTrue(putAway.waitForExistence(timeout: 5), "no summary")
        XCTAssertTrue(app.staticTexts["Gruppstorlek"].exists, "the summary has no group size")
        putAway.tap()
        app.tabBars.buttons["Sessioner"].tap()
        // "Torsdag 29 oktober, 14:02, 1 serie, .22, …": the demo sessions have two to four.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "1 serie,")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the session is not listed")
    }
}
