import XCTest

/// Runs Xcode's accessibility audit over each of the five tabs, with the demo data
/// (`-demo`: an in-memory store, seeded series and a series on the card).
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

    @MainActor
    func testPhotoTab() throws {
        let app = launch()
        open("Foto", in: app)
        try app.performAccessibilityAudit(for: .all)
        // And with the bundled photo read and its holes found.
        app.buttons["Prova med exempelfoto"].tap()
        XCTAssertTrue(app.buttons["Visa på tavlan"].waitForExistence(timeout: 120), "the sample photo was not scored")
        try app.performAccessibilityAudit(for: .all)
    }

    @MainActor
    func testAnalysisTab() throws {
        let app = launch()
        open("Analys", in: app)
        try app.performAccessibilityAudit(for: .all)
    }

    @MainActor
    func testSimulateTab() throws {
        let app = launch()
        open("Simulera", in: app)
        try app.performAccessibilityAudit(for: .all)
    }

    @MainActor
    func testLearnTab() throws {
        let app = launch()
        open("Lär dig", in: app)
        try app.performAccessibilityAudit(for: .all)
        app.buttons["Vad är felet?"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Åtta skott på tavlan"].waitForExistence(timeout: 10), "the quiz did not open")
        try app.performAccessibilityAudit(for: .all)
    }
}
