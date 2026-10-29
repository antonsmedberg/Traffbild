// A save the store refuses: rolled back, then redone from the card with the next change,
// without storing anything twice.

import Foundation
import SwiftData
import Testing
import TraffbildCore
@testable import Traffbild

/// Makes the next save fail as a refusing store would: rolled back, and false.
@MainActor
final class FailingSave {
    var next = false

    func save(_ context: ModelContext) -> Bool {
        guard next else { return context.saveOrRollback() }
        next = false
        context.rollback()
        return false
    }
}

@MainActor
@Suite("A save that fails")
struct SaveFailureTests {
    /// A store in memory; the container is kept, since a context outlives it only to crash.
    private let container = SessionStore.inMemory()
    private var context: ModelContext { container.mainContext }
    private let failing = FailingSave()

    /// The `number`th shot a tracker found (1 for the first), at `x` mm right of the centre.
    private func followed(_ number: Int, x: Double) -> TrackedShot {
        TrackedShot(number: number, fit: HoleFit(x: x, y: 0, sd: 0.3, fitted: Point(x: x, y: 0), correction: 0, method: .fit, score: 1),
                    appeared: Double(number), confirmed: Double(number) + 0.5)
    }

    private func receive(_ number: Int, on card: BoardCard) {
        card.receive([followed(number, x: Double(number))], origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
    }

    @Test("a failed save and then a working one store each followed hole once, in the series it was going into")
    func followedHolesOnce() throws {
        let card = BoardCard()
        card.saveChanges = failing.save
        card.startFollowing()
        receive(1, on: card)
        receive(2, on: card)
        failing.next = true
        receive(3, on: card)
        #expect(card.saveFailed)
        receive(4, on: card)
        #expect(try context.fetch(FetchDescriptor<StoredShot>()).map(\.shot.x).sorted() == [1, 2, 3, 4])
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 1)
        #expect(card.linked?.holes.map(\.shot.x) == [1, 2, 3, 4])
        #expect(!context.hasChanges, "saved")
    }

    @Test("after a failed save on a placed photo, the next tap goes on with the photo, each hole stored once")
    func photoGoesOn() throws {
        let session = Session(date: .now, caliber: 5.6)
        context.insert(session)
        let series = session.addSeries()
        let holes = [Shot(x: 10, y: 20, sd: 0.3), Shot(x: -30, y: 4, sd: 0.4), Shot(x: 55, y: -12, sd: 0.3)]
        for hole in holes { series.add(hole, origin: .photo) }
        _ = context.saveOrRollback()
        let recorder = SessionRecorder()
        recorder.place(holes, series: series, in: context)
        recorder.card.saveChanges = failing.save
        failing.next = true
        recorder.tap(Shot(x: 0, y: -40), caliber: 5.6, in: context)
        #expect(recorder.card.saveFailed)
        recorder.tap(Shot(x: 0, y: 40), caliber: 5.6, in: context)
        #expect(recorder.card.shots.count == 5, "the photo stays on the card, with both holes")
        #expect(series.holes.map(\.origin) == [.photo, .photo, .photo, .tapped, .tapped])
        #expect(try context.fetchCount(FetchDescriptor<StoredShot>()) == 5)
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 1)
    }
}
