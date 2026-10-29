// Holes tapped in while shots are followed: each is one of the series' shots, and none of
// them, nor any followed shot, is lost.

import Foundation
import SwiftData
import Testing
import TraffbildCore
@testable import Traffbild

@MainActor
@Suite("Tapping while shots are followed")
struct FollowingTests {
    /// A store in memory; the container is kept, since a context outlives it only to crash.
    private let container = SessionStore.inMemory()
    private var context: ModelContext { container.mainContext }

    /// The `number`th shot a tracker found (1 for the first), at `x` mm right of the centre.
    private func followed(_ number: Int, x: Double) -> TrackedShot {
        TrackedShot(number: number, fit: HoleFit(x: x, y: 0, sd: 0.3, fitted: Point(x: x, y: 0), correction: 0, method: .fit, score: 1),
                    appeared: Double(number), confirmed: Double(number) + 0.5)
    }

    private func receive(_ numbers: ClosedRange<Int>, on card: BoardCard) {
        card.receive(numbers.map { followed($0, x: Double($0)) }, origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
    }

    private func stored() throws -> [Series] {
        try context.fetch(FetchDescriptor<Session>()).flatMap(\.orderedSeries)
    }

    @Test("a hole tapped in takes a place in the series: the followed shot after a full card starts the next, none is dropped")
    func tappedHoleTakesAPlace() throws {
        let card = BoardCard()
        card.startFollowing()
        receive(1...3, on: card)
        card.add(Shot(x: 100, y: 0), origin: .tapped, caliber: 5.6, in: context)
        receive(4...10, on: card)
        let series = try stored()
        #expect(series.map { $0.holes.map(\.shot.x) } == [[1, 2, 3, 100, 4], [5, 6, 7, 8, 9], [10]])
        #expect(series.first?.holes[3].origin == .tapped)
        #expect(card.shots.map(\.x) == [10])
    }

    @Test("a hole tapped in before the first followed shot is saved in the series the shots go into")
    func tapBeforeTheFirstShot() throws {
        let card = BoardCard()
        card.startFollowing()
        card.add(Shot(x: 100, y: 0), origin: .tapped, caliber: 5.6, in: context)
        receive(1...2, on: card)
        #expect(card.shots.map(\.x) == [100, 1, 2], "the tapped hole stays on the card")
        #expect(try stored().map { $0.holes.map(\.shot.x) } == [[100, 1, 2]])
        #expect(!context.hasChanges, "saved")
    }
}
