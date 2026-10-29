// The board's model with the app's own assets: a new card takes the old one's place only once
// it is drawn. Run in the app on a simulator.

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
        #expect(model.stage.children.map(ObjectIdentifier.init) == [ObjectIdentifier(first.root)])

        let change = Task { await model.change(to: .sportec) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.scene === first, "the old card left before the new one was ready")
        #expect(model.stage.children.map(ObjectIdentifier.init) == [ObjectIdentifier(first.root)])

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
        #expect(model.stage.children.map(ObjectIdentifier.init) == [ObjectIdentifier(second.root)])
        #expect(second.highlight == ring, "the hole checked while the card was drawn is not ringed")
        #expect(!model.failed)
    }
}
