// The card on the board and the series it is saved as, driven as Skjut drives it, against
// an in-memory store.

import Foundation
import SwiftData
import Testing
import TraffbildCore
@testable import Traffbild

@MainActor
@Suite("The card and its saved series")
struct BoardCardTests {
    /// A store in memory; the container is kept, since a context outlives it only to crash.
    private let container = SessionStore.inMemory()
    private var context: ModelContext { container.mainContext }

    /// A photo's three holes saved as a session of one series.
    private func savedPhoto() -> (holes: [Shot], series: Series) {
        let session = Session(date: .now, caliber: 5.6)
        context.insert(session)
        let series = session.addSeries()
        let holes = [Shot(x: 10, y: 20, sd: 0.3), Shot(x: -30, y: 4, sd: 0.4), Shot(x: 55, y: -12, sd: 0.3)]
        for hole in holes { series.add(hole, origin: .photo) }
        _ = context.saveOrRollback()
        return (holes, series)
    }

    /// A card placed from a saved photo.
    private func placedPhoto() -> (card: BoardCard, series: Series) {
        let (holes, series) = savedPhoto()
        let card = BoardCard()
        card.place(holes, series: series)
        return (card, series)
    }

    /// The `number`th shot a tracker found (1 for the first), at `x` mm right of the centre.
    private func followed(_ number: Int, x: Double) -> TrackedShot {
        TrackedShot(number: number, fit: HoleFit(x: x, y: 0, sd: 0.3, fitted: Point(x: x, y: 0), correction: 0, method: .fit, score: 1),
                    appeared: Double(number), confirmed: Double(number) + 0.5)
    }

    private func edits() throws -> [ShotEdit] {
        try context.fetch(FetchDescriptor<ShotEdit>())
    }

    @Test("a placed photo's card keeps its series in step: a hole taken away stays removed, one tapped in is a missed one")
    func placedPhotoKeepsItsSeries() throws {
        let (card, series) = placedPhoto()
        card.remove(card.holes[1].id, caliber: 5.6, in: context)
        card.add(Shot(x: 0, y: -40), origin: .tapped, caliber: 5.6, in: context)
        #expect(series.holes.map(\.shot.x) == [10, 55, 0])
        #expect(series.shots.filter(\.removed).map(\.shot.x) == [-30])
        #expect(try edits().count == 2)
        #expect(!context.hasChanges, "saved")
    }

    @Test("one drag makes one edit, from where the hole was to where it was dropped, saved once on the drop")
    func oneDragOneEdit() throws {
        let (card, series) = placedPhoto()
        let id = card.holes[0].id
        for step in 1...10 {
            card.move(id, to: Shot(x: 10 + Double(step) / 2, y: 20))
        }
        #expect(try edits().isEmpty, "nothing is written while the finger moves")
        #expect(series.holes.first?.x == 10_000)
        card.drop(id, caliber: 5.6, in: context)
        let made = try edits()
        #expect(made.count == 1)
        #expect(made.first.map { ($0.fromX, $0.toX) } ?? (nil, nil) == (10_000, 15_000))
        #expect(card.holes.first?.shot.x == 15, "the card follows the finger")
        #expect(!context.hasChanges, "saved on the drop")
    }

    @Test("a photo placed while a recording is read ends the following: none of its next shots come onto the photo")
    func placedPhotoEndsTheFollowing() throws {
        let card = BoardCard()
        card.startFollowing()
        card.receive([followed(1, x: 10), followed(2, x: 20)], origin: .recording, caliber: 5.6, dated: { _ in .now }, in: context)
        let followedSeries = try #require(card.linked)
        let (holes, photo) = savedPhoto()
        card.place(holes, series: photo)
        card.receive([followed(3, x: 30)], origin: .recording, caliber: 5.6, dated: { _ in .now }, in: context)
        #expect(card.shots == holes, "the photo stays on the card")
        #expect(photo.holes.count == 3)
        #expect(followedSeries.holes.count == 2)
    }

    @Test("shots that come together across a series' end are all saved: the fifth before the sixth starts a card")
    func shotsAcrossASeriesEnd() throws {
        let card = BoardCard()
        card.startFollowing()
        for number in 1...4 {
            card.receive([followed(number, x: Double(number))], origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
        }
        let first = try #require(card.linked)
        card.receive([followed(5, x: 5), followed(6, x: 6)], origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
        let second = try #require(card.linked)
        #expect(first.holes.map(\.shot.x) == [1, 2, 3, 4, 5])
        #expect(second.holes.map(\.shot.x) == [6])
        #expect(second.session === first.session && second.number == 2)
        #expect(!context.hasChanges, "saved")
    }

    @Test("with ten shots a series, followed shots fill a card of ten before the next one starts")
    func tenShotSeries() throws {
        let card = BoardCard()
        card.capacity = 10
        card.startFollowing()
        card.receive((1...12).map { followed($0, x: Double($0)) }, origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
        let second = try #require(card.linked)
        let first = try #require(second.session?.orderedSeries.first)
        #expect(first.holes.map(\.shot.x) == (1...10).map(Double.init))
        #expect(second.holes.map(\.shot.x) == [11, 12])
    }

    @Test("a session deleted in Sessioner lets go of the card before anything is written into it")
    func deletedSessionUnlinks() throws {
        let (card, series) = placedPhoto()
        context.delete(try #require(series.session))
        try context.save()
        card.remove(card.holes[0].id, caliber: 5.6, in: context)
        card.add(Shot(x: 0, y: -40), origin: .tapped, caliber: 5.6, in: context)
        #expect(card.linked == nil)
        #expect(card.savedIn == nil)
        #expect(try context.fetchCount(FetchDescriptor<StoredShot>()) == 0)
        #expect(try edits().isEmpty)
        #expect(card.holes.count == 3, "the card itself goes on")
    }

    @Test("a session deleted in Sessioner reads as none on the card at once, before anything is written")
    func deletedSessionReadsAsNone() throws {
        let card = BoardCard()
        card.beginSeries(caliber: 5.6, at: .now, in: context)
        card.add(Shot(x: 1, y: 0), origin: .tapped, caliber: 5.6, in: context)
        context.delete(try #require(card.session))
        try context.save()
        #expect(card.session == nil)
    }

    @Test("a followed session deleted in Sessioner: the next shot is saved in a session of its own")
    func deletedFollowedSession() throws {
        let card = BoardCard()
        card.startFollowing()
        card.receive([followed(1, x: 1), followed(2, x: 2)], origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
        let gone = try #require(card.linked?.session)
        context.delete(gone)
        try context.save()
        card.receive([followed(3, x: 3)], origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
        let sessions = try context.fetch(FetchDescriptor<Session>())
        #expect(sessions.count == 1)
        #expect(sessions.first?.orderedSeries.first?.holes.map(\.shot.x) == [1, 2, 3])
    }

    @Test("a save that fails is rolled back: the card lets go of its series and says so, and leaves nothing to fail the next save")
    func failedSaveRollsBack() throws {
        // A store on disk opened read-only: every save fails.
        let directory = URL.temporaryDirectory.appending(path: "BoardCardTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = SessionStore.open(in: directory, demo: false)
        let schema = Schema(versionedSchema: StoreV1.self)
        let readOnly = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: SessionStore.url(in: directory),
                                                                                         allowsSave: false))
        let context = readOnly.mainContext
        let session = Session(date: .now, caliber: 5.6)
        context.insert(session)
        let series = session.addSeries()
        series.add(Shot(x: 10, y: 20), origin: .photo)
        let card = BoardCard()
        card.place([Shot(x: 10, y: 20)], series: series)
        card.add(Shot(x: 0, y: -40), origin: .tapped, caliber: 5.6, in: context)
        #expect(card.saveFailed)
        #expect(card.linked == nil)
        #expect(!context.hasChanges, "rolled back, not left to fail every later save")
    }
}
