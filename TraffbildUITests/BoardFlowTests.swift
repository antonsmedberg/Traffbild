import XCTest

/// The board's flows that only a finger and the system's pickers reach: following a
/// recording from Photos, moving a hole and checking one, on the demo card (`-demo`).
final class BoardFlowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        app.launch()
        let tab = app.tabBars.buttons["Skjut"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "no Skjut tab")
        tab.tap()
        return app
    }

    /// The board, once it has loaded and answers a tap.
    @MainActor
    private func board(in app: XCUIApplication) -> XCUIElement {
        let board = app.descendants(matching: .any)["Tavla"]
        XCTAssertTrue(board.waitForExistence(timeout: 10), "no board")
        return board
    }

    /// Hole 1 of the demo card sits at (-20.1, 18.56) mm. Straight, the board shows 136 mm
    /// either side of its centre: half the card's height and 5 %.
    @MainActor
    private func holeOne(on board: XCUIElement) -> XCUICoordinate {
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5 - 20.1 / 271.95, dy: 0.5 - 18.56 / 271.95))
    }

    @MainActor
    func testFollowFromPhotosOpensPicker() throws {
        let app = launch()
        let source = app.buttons["Var skotten kommer från"]
        XCTAssertTrue(source.waitForExistence(timeout: 10), "no source menu")
        source.tap()
        let photos = app.buttons["Film från Bilder"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "no Photos item in the menu")
        photos.tap()
        XCTAssertTrue(app.buttons["Avbryt"].waitForExistence(timeout: 10), "the Photos picker did not open")
    }

    /// Held a moment, hole 1 lifts and follows the finger: the card keeps its five holes, and
    /// the first is somewhere else.
    @MainActor
    func testHoldAndDragMovesHole() throws {
        let app = launch()
        let board = board(in: app)
        let before = try XCTUnwrap(board.value as? String)
        // The board takes a moment to load; until then a hold lifts nothing.
        let check = app.buttons["Klar"]
        for _ in 0..<5 where !check.exists {
            holeOne(on: board).tap()
            _ = check.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(check.exists, "the board did not load")
        check.tap()
        holeOne(on: board).press(forDuration: 0.6, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.25)))
        let after = try XCTUnwrap(board.value as? String)
        XCTAssertTrue(after.hasPrefix("5 skott"), "the card lost a hole: \(after)")
        XCTAssertNotEqual(before, after, "hole 1 did not move")
    }

    @MainActor
    func testHoleCheckLocksSourceMenu() throws {
        let app = launch()
        let board = board(in: app)
        let source = app.buttons["Var skotten kommer från"]
        XCTAssertTrue(source.waitForExistence(timeout: 10) && source.isEnabled, "no source menu to lock")
        let done = app.buttons["Klar"]
        // The board takes a moment to load; until then a tap does nothing.
        for _ in 0..<5 where !done.exists {
            holeOne(on: board).tap()
            _ = done.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(done.exists, "the hole check did not open")
        XCTAssertFalse(source.isEnabled, "a photo or a recording can replace the card under the hole check")
    }
}
