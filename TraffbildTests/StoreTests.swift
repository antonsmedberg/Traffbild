// The session store: where it lives and what a bad file does to launch, what a deleted
// session takes with it, and the edits that keep a hole's original place.

import Foundation
import SwiftData
import Testing
import TraffbildCore
@testable import Traffbild

@MainActor
@Suite("Session store")
struct StoreTests {
    /// A folder of its own for one test's store files.
    private func folder() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "StoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private let junk = Data("not a store".utf8)

    @Test("the sessions open in a file of their own: the earlier builds' store beside it is never read")
    func opensBesideTheEarlierStore() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = directory.appending(path: "default.store")
        try junk.write(to: earlier)
        do {
            let (container, failed) = SessionStore.open(in: directory, demo: false)
            #expect(!failed)
            container.mainContext.insert(Session(date: .now, caliber: 5.6))
            try container.mainContext.save()
        }
        let (again, failed) = SessionStore.open(in: directory, demo: false)
        #expect(!failed)
        #expect(try again.mainContext.fetchCount(FetchDescriptor<Session>()) == 1)
        #expect(try Data(contentsOf: earlier) == junk)
    }

    @Test("a store file that won't open leaves launch in memory, says so, and is left as it was")
    func brokenStoreFallsBackToMemory() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = SessionStore.url(in: directory)
        try junk.write(to: file)
        let (container, failed) = SessionStore.open(in: directory, demo: false)
        #expect(failed)
        container.mainContext.insert(Session(date: .now, caliber: 5.6))
        try container.mainContext.save()
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Session>()) == 1)
        #expect(try Data(contentsOf: file) == junk)
    }

    @Test("a deleted session takes its series, holes and edits with it")
    func deleteCascades() throws {
        // The container is kept: a context outlives its container only to crash.
        let container = SessionStore.inMemory()
        let context = container.mainContext
        let session = Session(date: .now, caliber: 5.6)
        context.insert(session)
        for _ in 0..<2 {
            let series = session.addSeries()
            let hole = series.add(Shot(x: 10, y: 20, sd: 0.3), origin: .photo)
            hole.move(to: Shot(x: 11, y: 20), at: .now)
            _ = series.addMissed(Shot(x: -30, y: 4), at: .now)
        }
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<ShotEdit>()) == 4)
        context.delete(session)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Series>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<StoredShot>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ShotEdit>()) == 0)
    }

    @Test("a hole is kept in whole micrometres; moving, removing and putting one in by hand each keep where it was")
    func editsKeepTheOriginal() throws {
        // The container is kept: a context outlives its container only to crash.
        let container = SessionStore.inMemory()
        let context = container.mainContext
        let session = Session(date: .now, caliber: 5.6)
        context.insert(session)
        let series = session.addSeries()
        let found = series.add(Shot(x: 12.3456, y: -7.0004, sd: 0.4449), origin: .photo)
        #expect((found.x, found.y, found.sd) == (12_346, -7_000, 445))
        #expect(found.shot == Shot(x: 12.346, y: -7, sd: 0.445))
        #expect(found.edits.isEmpty, "a found hole is no edit")

        let first = Date(timeIntervalSince1970: 1_000)
        found.move(to: Shot(x: 13, y: -7), at: first)
        found.move(to: Shot(x: 13, y: -7), at: .now)
        #expect(found.edits.count == 1, "a move to the same place is no edit")
        #expect((found.x, found.y, found.sd) == (13_000, -7_000, 0), "a hole placed by hand is exact")
        found.remove(at: .now)
        found.remove(at: .now)
        let missed = series.addMissed(Shot(x: 40, y: 0), at: .now)
        try context.save()

        let edits = found.edits.sorted { $0.date < $1.date }
        #expect(edits.count == 2)
        #expect(edits[0].date == first)
        #expect((edits[0].fromX, edits[0].fromY, edits[0].toX, edits[0].toY) == (12_346, -7_000, 13_000, -7_000))
        #expect((edits[1].fromX, edits[1].fromY, edits[1].toX, edits[1].toY) == (13_000, -7_000, nil, nil))
        #expect(found.removed && series.shots.count == 2, "a removed hole stays")
        #expect(series.holes.map(\.number) == [2], "and is left out of the holes")
        #expect(missed.origin == .tapped && missed.number == 2)
        let put = try #require(missed.edits.first)
        #expect((put.fromX, put.fromY, put.toX, put.toY) == (nil, nil, 40_000, 0))
        #expect(session.addSeries().number == 2)
    }
}
