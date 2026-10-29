// A session on Skjut as the shooter runs it, series by series, against an in-memory store.

import Foundation
import SwiftData
import Testing
import TraffbildCore
@testable import Traffbild

@MainActor
@Suite("A session on Skjut")
struct SessionRecorderTests {
    /// A store in memory; the container is kept, since a context outlives it only to crash.
    private let container = SessionStore.inMemory()
    private var context: ModelContext { container.mainContext }

    /// The `n`th tap, `n` mm right of the centre.
    private func tap(_ n: Int, on recorder: SessionRecorder) {
        recorder.tap(Shot(x: Double(n), y: 0), caliber: 5.6, in: context)
    }

    private func sessions() throws -> [Session] {
        try context.fetch(FetchDescriptor<Session>())
    }

    @Test("a tapped series is saved as it is tapped, without edits, and ends when the card is full")
    func tappedSeries() throws {
        let recorder = SessionRecorder()
        for n in 1...4 { tap(n, on: recorder) }
        #expect(recorder.seriesRunning, "the first tap starts the series")
        tap(5, on: recorder)
        #expect(!recorder.seriesRunning, "five holes end it")
        let series = try #require(recorder.session?.orderedSeries.first)
        #expect(series.holes.map(\.shot.x) == [1, 2, 3, 4, 5])
        #expect(series.holes.allSatisfy { $0.origin == .tapped })
        #expect(try context.fetchCount(FetchDescriptor<ShotEdit>()) == 0, "the shooter's own shots, not corrections")
        #expect(!context.hasChanges, "saved")
    }

    @Test("the tap after a full card starts the session's next series on a fresh card")
    func nextSeries() throws {
        let recorder = SessionRecorder()
        for n in 1...6 { tap(n, on: recorder) }
        let session = try #require(recorder.session)
        #expect(session.orderedSeries.map { $0.holes.count } == [5, 1])
        #expect(recorder.card.shots.map(\.x) == [6])
        #expect(recorder.card.savedIn?.series == 2)
        #expect(try sessions().count == 1)
        #expect(recorder.cardsStarted == 2)
    }

    @Test("Ångra on a full card makes room in the same series: the next tap goes into it")
    func undoOnAFullCard() throws {
        let recorder = SessionRecorder()
        for n in 1...5 { tap(n, on: recorder) }
        let last = try #require(recorder.card.holes.last)
        recorder.card.remove(last.id, caliber: 5.6, in: context)
        #expect(recorder.seriesRunning)
        tap(6, on: recorder)
        let series = try #require(recorder.session?.orderedSeries)
        #expect(series.count == 1)
        #expect(series.first?.holes.map(\.shot.x) == [1, 2, 3, 4, 6])
        #expect(recorder.cardsStarted == 1)
    }

    @Test("with ten shots a series, ten taps fill one card")
    func tenTaps() throws {
        let recorder = SessionRecorder()
        recorder.card.capacity = 10
        for n in 1...10 { tap(n, on: recorder) }
        #expect(!recorder.seriesRunning)
        #expect(recorder.session?.orderedSeries.map { $0.holes.count } == [10])
        tap(11, on: recorder)
        #expect(recorder.session?.orderedSeries.map { $0.holes.count } == [10, 1])
    }

    @Test("a tapped series whose holes were all undone is gone on with, not counted, and not kept")
    func undoneSeries() throws {
        let recorder = SessionRecorder()
        for n in 1...5 { tap(n, on: recorder) }
        tap(6, on: recorder)
        let last = try #require(recorder.card.holes.last)
        recorder.card.remove(last.id, caliber: 5.6, in: context)
        recorder.endSeries()
        recorder.startSeries(caliber: 5.6, in: context)
        #expect(recorder.card.savedIn?.series == 2, "Starta serie goes on with the series emptied by Ångra")
        let ended = try #require(recorder.endSession(in: context))
        #expect(ended.orderedSeries.map(\.number) == [1])
        #expect(ended.stats.seriesTotals.count == 1)
    }

    @Test("a followed series whose holes were all taken away stays: its edits are what the finder got wrong")
    func emptiedFoundSeriesStays() throws {
        let recorder = SessionRecorder()
        tap(1, on: recorder)
        recorder.card.startFollowing()
        let found = [1, 2].map { n in
            TrackedShot(number: n, fit: HoleFit(x: Double(n), y: 9, sd: 0.3, fitted: Point(x: Double(n), y: 9), correction: 0, method: .fit, score: 1),
                        appeared: Double(n), confirmed: Double(n) + 0.5)
        }
        recorder.card.receive(found, origin: .camera, caliber: 5.6, dated: { _ in .now }, in: context)
        for hole in recorder.card.holes { recorder.card.remove(hole.id, caliber: 5.6, in: context) }
        let ended = try #require(recorder.endSession(in: context))
        #expect(ended.orderedSeries.map { $0.shots.count } == [1, 2])
        #expect(ended.stats.seriesTotals.count == 1)
    }

    @Test("the scoreboard's inner tens are the session's while one is under way, as the total beside them; the card's without one")
    func scoreboardInnerTens() throws {
        let recorder = SessionRecorder()
        // Series 1: five inner tens, 1 mm out. Series 2: one 8, 60 mm low.
        for _ in 1...5 { recorder.tap(Shot(x: 1, y: 0), caliber: 5.6, in: context) }
        recorder.tap(Shot(x: 0, y: -60), caliber: 5.6, in: context)
        let figures = recorder.sessionFigures(caliber: 5.6)
        #expect(figures.total == 58)
        #expect(figures.innerTens == 5, "the session's, not series 2's")
        // A card that is no session (a photo's, or the demo card): its own inner tens.
        let card = SessionRecorder([Shot(x: 1, y: 0), Shot(x: 0, y: -60)]).sessionFigures(caliber: 5.6)
        #expect(card.total == nil)
        #expect(card.innerTens == 1)
    }

    @Test("Starta serie again before a shot goes on with the same series")
    func startedTwice() throws {
        let recorder = SessionRecorder()
        recorder.startSeries(caliber: 5.6, in: context)
        recorder.endSeries()
        recorder.startSeries(caliber: 5.6, in: context)
        #expect(recorder.session?.series.count == 1)
    }

    @Test("Avsluta session keeps the session without a series never shot in, and deletes one with no holes")
    func endSession() throws {
        let recorder = SessionRecorder()
        recorder.startSeries(caliber: 5.6, in: context)
        #expect(recorder.endSession(in: context) == nil)
        #expect(try sessions().isEmpty, "nothing was shot")

        tap(1, on: recorder)
        tap(2, on: recorder)
        recorder.endSeries()
        recorder.startSeries(caliber: 5.6, in: context)
        let ended = try #require(recorder.endSession(in: context))
        #expect(ended.orderedSeries.map { $0.holes.count } == [2])
        #expect(try sessions().count == 1)
        #expect(recorder.session == nil)
        #expect(!context.hasChanges, "saved")
    }

    @Test("a flag is saved with the hole, counted in the session, and taken off again")
    func flag() throws {
        let recorder = SessionRecorder()
        tap(1, on: recorder)
        let hole = try #require(recorder.card.holes.first)
        recorder.card.toggleFlag(hole.id, in: context)
        let stored = try #require(recorder.session?.orderedSeries.first?.holes.first)
        #expect(stored.flagged)
        #expect(recorder.session?.stats.flagged == 1)
        recorder.card.toggleFlag(hole.id, in: context)
        #expect(!stored.flagged)
        #expect(!context.hasChanges, "saved")
    }

    #if DEBUG
    @Test("demo shots come in as the session's taps, series after series, and stop when the session ends")
    func demoShots() async throws {
        let recorder = SessionRecorder()
        recorder.startDemo(caliber: 5.6, in: context, every: .milliseconds(5))
        #expect(recorder.demoRunning)
        for _ in 0..<400 where (recorder.session?.series.flatMap(\.holes).count ?? 0) < 7 {
            try await Task.sleep(for: .milliseconds(5))
        }
        let session = try #require(recorder.endSession(in: context))
        #expect(!recorder.demoRunning)
        let counts = session.orderedSeries.map { $0.holes.count }
        #expect(counts.count == 2 && counts.first == 5, "five on the first card, the rest on the next: \(counts)")
        #expect(session.orderedSeries.flatMap(\.holes).allSatisfy { $0.origin == .tapped })
        try await Task.sleep(for: .milliseconds(50))
        #expect(session.orderedSeries.map { $0.holes.count } == counts, "nothing comes in after the session ended")
        #expect(!context.hasChanges, "saved")
    }
    #endif

    @Test("a reviewed photo ends the session under way; a tap on it is a hole the finder missed, and a full one stays as it is")
    func placedPhoto() throws {
        let recorder = SessionRecorder()
        tap(1, on: recorder)
        tap(2, on: recorder)
        let tapped = try #require(recorder.session)

        let photo = Session(date: .now, caliber: 5.6)
        context.insert(photo)
        let series = photo.addSeries()
        let holes = [Shot(x: 10, y: 20, sd: 0.3), Shot(x: -30, y: 4, sd: 0.4), Shot(x: 55, y: -12, sd: 0.3)]
        for hole in holes { series.add(hole, origin: .photo) }
        _ = context.saveOrRollback()
        recorder.place(holes, series: series, in: context)
        #expect(recorder.session == nil)
        #expect(tapped.orderedSeries.first?.holes.count == 2, "the tapped session is kept")

        tap(3, on: recorder)
        tap(4, on: recorder)
        #expect(series.holes.map(\.origin) == [.photo, .photo, .photo, .tapped, .tapped])
        #expect(try context.fetchCount(FetchDescriptor<ShotEdit>()) == 2, "each kept as a correction")
        tap(5, on: recorder)
        #expect(recorder.card.shots.count == 5, "a tap on a full photo card starts nothing")
        #expect(try sessions().count == 2)
    }
}
