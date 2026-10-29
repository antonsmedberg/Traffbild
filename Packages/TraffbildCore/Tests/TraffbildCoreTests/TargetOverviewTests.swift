// The overview of a session's holes on Sessioner's page: how much of the target it shows.

import Testing
@testable import TraffbildCore

@Suite("The target overview")
struct TargetOverviewTests {
    @Test("the whole 6 ring and a margin, whatever the holes", arguments: [[], [Point(x: 20, y: -30)], [Point(x: -100, y: 60)]])
    func sixRing(holes: [Point]) {
        #expect(overviewHalf(holes, caliber: 5.6) == ringRadius(6) + 5)
    }

    @Test("wider for a hole further out, its whole hole and a margin in view")
    func farHoles() {
        // A low 4 with .22: 160 mm down, 2,8 mm of hole round it.
        #expect(overviewHalf([Point(x: 3, y: 4), Point(x: 0, y: -160)], caliber: 5.6) == 160 + 2.8 + 5)
        // Out to the left with 9 mm: the larger of the two distances from the axes counts.
        #expect(overviewHalf([Point(x: -140, y: 90)], caliber: 9.0) == 140 + 4.5 + 5)
    }
}
