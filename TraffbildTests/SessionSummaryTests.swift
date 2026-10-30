// How the summary says where to move the hits, and how a session's page and its row in
// Sessioner say when it was.

import Foundation
import Testing
import TraffbildCore
@testable import Traffbild

@Suite("The session summary")
struct SessionSummaryTests {
    @Test("the move in mm, the way the hits should go, and in clicks once the click value is known")
    func move() {
        // A group 6 mm left and 8 mm low: the hits go right and up.
        let mpi = Point(x: -6, y: -8)
        #expect(SessionSummary.moveText(sightCorrection(mpi)) == "6,0 mm åt höger, 8,0 mm uppåt")
        #expect(SessionSummary.moveText(sightCorrection(mpi, clickMM: 4)) == "6,0 mm åt höger (2 klick), 8,0 mm uppåt (2 klick)")
    }

    @Test("each series' total shows with two series or more; with one, or one and an empty one, the sum says it")
    func perSeries() {
        let ten = Shot(x: 3, y: 4)
        let eight = Shot(x: 0, y: 60)
        #expect(SessionSummary.perSeries(sessionStats([[ten, eight], [eight]], caliber: 5.6)) == "18 · 8")
        #expect(SessionSummary.perSeries(sessionStats([[ten, eight]], caliber: 5.6)) == nil)
        #expect(SessionSummary.perSeries(sessionStats([[ten, eight], []], caliber: 5.6)) == nil)
    }

    @Test("a move under 0,05 mm is left out, and with neither left there is none")
    func smallMoves() {
        #expect(SessionSummary.moveText(sightCorrection(Point(x: 0.02, y: 3))) == "3,0 mm nedåt")
        #expect(SessionSummary.moveText(sightCorrection(Point(x: 0.01, y: -0.04))) == "Ingen")
    }

    @Test("a session's page says its weekday and time under the date, the weekday with a capital, and its calibre")
    func pageSubtitle() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 14, minute: 2)))
        #expect(SessionDetail.subtitle(date: date, caliber: Caliber.twentyTwo.diameter) == "Torsdag 14:02 · .22")
    }

    @Test("a session in Sessioner is titled by its day, with a capital, and says its time, series, calibre and inner tens")
    func listRow() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 10, minute: 13)))
        #expect(SessionRow.title(date) == "Torsdag 22 oktober")
        let ten = Shot(x: 0, y: 0)
        let eight = Shot(x: 0, y: 60)
        #expect(SessionRow.detail(date: date, stats: sessionStats([[ten, eight], [eight]], caliber: 5.6), caliber: 5.6)
            == ["10:13", "2 serier", ".22", "1 inre tia"])
        #expect(SessionRow.detail(date: date, stats: sessionStats([[eight]], caliber: 5.6), caliber: 5.6) == ["10:13", "1 serie", ".22"])
    }
}
