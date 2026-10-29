// The session's numbers against a session worked out by hand: two series round a mean point
// of impact at (-6, -8), 10 mm towards 7 o'clock.

import Foundation
import Testing
@testable import TraffbildCore

@Suite("Session statistics")
struct SessionStatsTests {
    /// Five shots 50 mm from (-6, -8) in four directions and one on it: 10, 9, 8, 9, 9. The
    /// fourth is measured to 1 mm and its gauge is 1,81 mm inside the 9's edge, so it is flagged.
    let first = [Shot(x: -6, y: -8), Shot(x: 24, y: 32), Shot(x: -36, y: -48), Shot(x: 34, y: -38, sd: 1), Shot(x: -46, y: 22)]
    /// Two shots 45,2 mm either side of (-6, -8); the first has its gauge exactly on the 9's
    /// edge, so it is flagged: 9, 9.
    let second = [Shot(x: 0, y: -52.8), Shot(x: -12, y: 36.8)]

    @Test("totals, inner tens and the holes to check with the gauge")
    func totals() {
        let stats = sessionStats([first, second], caliber: 5.6)
        #expect(stats.seriesTotals == [45, 18])
        #expect(stats.total == 63)
        #expect(stats.innerTens == 1)
        #expect(stats.flagged == 2)
        #expect(stats.shots == 7)
    }

    @Test("the mean point of impact in mm and as a clock reading, and the mean radius")
    func centreAndRadius() throws {
        let stats = sessionStats([first, second], caliber: 5.6)
        let mpi = try #require(stats.mpi)
        close(mpi.x, -6)
        close(mpi.y, -8)
        close(try #require(stats.offset), 10)
        #expect(stats.clock == "7")
        // (0 + 4 × 50 + 2 × 45,2) / 7: 45,2² = 6² + 44,8².
        close(try #require(stats.meanRadius), 290.4 / 7)
    }

    @Test("the group size is the widest centre-to-centre distance plus the calibre", arguments: [5.6, 9.0])
    func groupSize(caliber: Double) throws {
        // (24, 32) to (-36, -48) and (34, -38) to (-46, 22) are both 100 mm apart.
        let stats = sessionStats([first, second], caliber: caliber)
        close(try #require(stats.groupSize), 100 + caliber)
    }

    @Test("the sight correction from the session's centre, in whole clicks")
    func sightClicks() throws {
        let mpi = try #require(sessionStats([first, second], caliber: 5.6).mpi)
        // 6 mm left and 8 mm low: the hits go 6 mm right and 8 mm up, 2,4 and 3,2 clicks of 2,5 mm.
        let correction = sightCorrection(mpi, clickMM: 2.5)
        close(correction.horizontal.mm, 6)
        close(correction.vertical.mm, 8)
        #expect(correction.horizontal.direction == .right && correction.horizontal.clicks == 2)
        #expect(correction.vertical.direction == .up && correction.vertical.clicks == 3)
    }

    @Test("a series with no holes adds no total: the totals are the series that were shot")
    func emptySeries() {
        let stats = sessionStats([first, [], second], caliber: 5.6)
        #expect(stats.seriesTotals == [45, 18])
        #expect(stats.total == 63)
    }

    @Test("without shots there is nothing to measure, and one shot has no group")
    func fewShots() throws {
        let empty = sessionStats([], caliber: 5.6)
        #expect(empty.seriesTotals.isEmpty && empty.total == 0 && empty.shots == 0)
        #expect(empty.mpi == nil && empty.offset == nil && empty.clock == nil)
        #expect(empty.groupSize == nil && empty.meanRadius == nil)

        let one = sessionStats([[Shot(x: 3, y: 4)], []], caliber: 5.6)
        #expect(one.seriesTotals == [10] && one.total == 10 && one.innerTens == 1)
        close(try #require(one.offset), 5)
        #expect(one.groupSize == nil && one.meanRadius == nil)
    }
}
