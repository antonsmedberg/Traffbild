// The board's model with the app's own assets: a new card takes the old one's place only once
// it is drawn, a card asked for again is waited for, and a change back to the card on show
// keeps it. Run in the app on a simulator.

import CoreGraphics
import RealityKit
import Testing
import TraffbildBoard
import TraffbildCore
@testable import Traffbild

@MainActor
@Suite("The board's model")
struct BoardModelTests {
    @Test("a card change keeps the old card on show until the new one is drawn, then shows only the new one, ringing the hole checked meanwhile")
    func cardChange() async throws {
        let model = BoardModel()
        model.viewSize = CGSize(width: 370, height: 370)
        let holes = [BoardHole(centre: Point(x: -20.1, y: 18.56), caliber: 5.6, variant: 0)]
        model.show(holes, highlight: nil)
        await model.change(to: .gesab)
        let first = try #require(model.scene)
        #expect(model.stage?.children.map(ObjectIdentifier.init) == [ObjectIdentifier(first.root)])

        let change = Task { await model.change(to: .sportec) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.scene === first, "the old card left before the new one was ready")
        #expect(model.stage?.children.map(ObjectIdentifier.init) == [ObjectIdentifier(first.root)])

        // A different hole checked every few milliseconds until the swap, so the last lands
        // while the new card is being drawn.
        var ring: BoardHighlight?
        var step = 0.0
        while model.scene === first && !model.failed {
            ring = BoardHighlight(centre: Point(x: -20.1 + step, y: 18.56), gauge: 2.8)
            model.show(holes, highlight: ring)
            step += 0.01
            try await Task.sleep(for: .milliseconds(5))
        }

        await change.value
        let second = try #require(model.scene)
        #expect(second.sheet == .sportec)
        #expect(model.stage?.children.map(ObjectIdentifier.init) == [ObjectIdentifier(second.root)])
        #expect(second.highlight == ring, "the hole checked while the card was drawn is not ringed")
        #expect(!model.failed)
    }

    @Test("asked again for the card that is loading, the change returns only once that card is on the stage")
    func askedAgainWhileLoading() async throws {
        let model = BoardModel()
        model.viewSize = CGSize(width: 370, height: 370)
        let first = Task { await model.change(to: .gesab) }
        try await Task.sleep(for: .milliseconds(20))
        await model.change(to: .gesab)
        #expect(model.scene?.sheet == .gesab, "it returned before the card was on the stage")
        await first.value
    }

    @Test("a change during the first load: the card asked for last is the one on the stage")
    func changeDuringTheFirstLoad() async throws {
        let model = BoardModel()
        model.viewSize = CGSize(width: 370, height: 370)
        let first = Task { await model.change(to: .gesab) }
        try await Task.sleep(for: .milliseconds(20))
        await model.change(to: .sportec)
        let scene = try #require(model.scene)
        #expect(scene.sheet == .sportec)
        await first.value
        #expect(model.scene === scene)
        #expect(model.stage?.children.map(ObjectIdentifier.init) == [ObjectIdentifier(scene.root)])
    }

    @Test("back to the card on show while another loads: the card on show stays, and the other load is dropped")
    func backToTheCardOnShow() async throws {
        let model = BoardModel()
        model.viewSize = CGSize(width: 370, height: 370)
        await model.change(to: .gesab)
        let shown = try #require(model.scene)
        let other = Task { await model.change(to: .sportec) }
        try await Task.sleep(for: .milliseconds(50))
        await model.change(to: .gesab)
        #expect(model.scene === shown)
        await other.value
        #expect(model.scene === shown, "the dropped load took the card's place")
        #expect(model.stage?.children.map(ObjectIdentifier.init) == [ObjectIdentifier(shown.root)])
        #expect(!model.failed)
    }
}
