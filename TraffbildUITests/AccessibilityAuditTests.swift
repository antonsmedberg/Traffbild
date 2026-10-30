import XCTest

/// Runs Xcode's accessibility audit over each tab, with the demo data
/// (`-demo`: an in-memory store, seeded sessions and a series on the card).
final class AccessibilityAuditTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        app.launch()
        return app
    }

    @MainActor
    private func open(_ tab: String, in app: XCUIApplication) {
        let button = app.tabBars.buttons[tab]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no tab \(tab)")
        button.tap()
    }

    @MainActor
    func testShootTab() throws {
        let app = launch()
        open("Skjut", in: app)
        try app.performAccessibilityAudit(for: .all)
    }

    /// The series card open over the scoreboard and the strip, on the demo card.
    @MainActor
    func testSeriesCard() throws {
        let app = launch()
        open("Skjut", in: app)
        let pill = app.buttons["Serien"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "no series pill")
        pill.tap()
        XCTAssertTrue(app.buttons["Stäng"].waitForExistence(timeout: 5), "the series card did not open")
        try app.performAccessibilityAudit(for: .all)
    }

    /// The hole check over the board, opened on the demo card's first hole.
    @MainActor
    func testHoleCheck() throws {
        let app = launch()
        open("Skjut", in: app)
        let board = app.descendants(matching: .any)["Tavla"]
        XCTAssertTrue(board.waitForExistence(timeout: 10), "no board")
        // Hole 1 sits at (-20.1, 18.56) mm. Straight, the board shows 136 mm either side of
        // the centre: half the card's height and 5 %.
        let hole = board.coordinate(withNormalizedOffset: CGVector(dx: 0.5 - 20.1 / 271.95, dy: 0.5 - 18.56 / 271.95))
        let done = app.buttons["Klar"]
        // The board takes a moment to load; until then a tap does nothing.
        for _ in 0..<5 where !done.exists {
            hole.tap()
            _ = done.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(done.exists, "the hole check did not open")
        try app.performAccessibilityAudit(for: .all)
    }

    /// The review of the bundled photo once it is read and its holes found (`-samplePhoto`
    /// opens it over Skjut).
    @MainActor
    func testImageReview() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-samplePhoto", "-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        app.launch()
        XCTAssertTrue(app.buttons["Lägg på tavlan"].waitForExistence(timeout: 120), "the sample photo was not scored")
        try app.performAccessibilityAudit(for: .all)
    }

    /// The summary as a session ends on Skjut, with demo shots (debug builds) for the session.
    @MainActor
    func testSessionSummary() throws {
        let app = launch()
        open("Skjut", in: app)
        let source = app.buttons["Var skotten kommer från"]
        XCTAssertTrue(source.waitForExistence(timeout: 10), "no source menu")
        source.tap()
        let demo = app.buttons["Starta demoskott"]
        XCTAssertTrue(demo.waitForExistence(timeout: 5), "no demo shots in the menu")
        demo.tap()
        // One every two seconds: three of them.
        let board = app.descendants(matching: .any)["Tavla"]
        let three = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", "3 skott"), object: board)
        XCTAssertEqual(XCTWaiter.wait(for: [three], timeout: 15), .completed, "the demo shots did not come")
        app.buttons["Avsluta session"].tap()
        XCTAssertTrue(app.buttons["Klar"].waitForExistence(timeout: 5), "no summary")
        try app.performAccessibilityAudit(for: .all)
    }

    /// The demo sessions by week, then the newest one opened.
    @MainActor
    func testSessionsTab() throws {
        let app = launch()
        open("Sessioner", in: app)
        try app.performAccessibilityAudit(for: .all)
        // A row reads as one: "Torsdag 22 oktober, 10:13, 4 serier, .22, 6 inre tior, 190".
        let newest = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "serier")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10), "no session listed")
        newest.tap()
        XCTAssertTrue(app.staticTexts["Serie 1"].waitForExistence(timeout: 10), "the session did not open")
        try app.performAccessibilityAudit(for: .all)
    }


    @MainActor
    func testSettingsTab() throws {
        let app = launch()
        open("Inställningar", in: app)
        try app.performAccessibilityAudit(for: .all)
    }
}
