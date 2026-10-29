// What the phone does as holes come and go on the card.

import SwiftUI
import Testing
@testable import Traffbild

@Suite("Feedback as holes come and go")
struct ShotFeedbackTests {
    private let card = [HoleTick(id: 1, value: 9), HoleTick(id: 2, value: 10), HoleTick(id: 3, value: 8)]

    @Test("a 10 lands with a firm tap, any other value with a soft one")
    func landing() {
        #expect(HoleFeedback.haptic(card, card + [HoleTick(id: 4, value: 10)]) == .impact(weight: .heavy))
        #expect(HoleFeedback.haptic(card, card + [HoleTick(id: 4, value: 7)]) == .impact(flexibility: .soft, intensity: 0.6))
        #expect(HoleFeedback.haptic([], [HoleTick(id: 1, value: 0)]) == .impact(flexibility: .soft, intensity: 0.6))
    }

    @Test("the first hole on a fresh card has landed too, whatever the last card held")
    func freshCard() {
        let first = HoleTick(id: 9, value: 10)
        #expect([first].added(since: card) == first)
        #expect(HoleFeedback.haptic(card, [first]) == .impact(weight: .heavy))
    }

    @Test("a hole taken off gives a medium tap")
    func removal() {
        #expect(HoleFeedback.haptic(card, [card[0], card[2]]) == .impact(weight: .medium))
        #expect(HoleFeedback.haptic(card, Array(card.dropLast())) == .impact(weight: .medium))
    }

    @Test("nothing for a whole card at once, a cleared card or a moved hole")
    func nothing() {
        let photo = (10...14).map { HoleTick(id: $0, value: 8) }
        #expect(HoleFeedback.haptic([], photo) == nil, "a photo's holes placed")
        #expect(HoleFeedback.haptic(card, photo) == nil)
        #expect(HoleFeedback.haptic(card, []) == nil, "a fresh, empty card")
        var moved = card
        moved[1].value = 9
        #expect(HoleFeedback.haptic(card, moved) == nil, "a moved hole: the drag has its own tick")
        #expect(moved.added(since: card) == nil)
    }
}
