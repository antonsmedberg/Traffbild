// The rest of the shared rules from SPEC v4: Student's t, the pooled centre test and the
// score check.

import Foundation
import Testing
@testable import TraffbildCore

@Suite("SPEC v4 and the rest of the shared rules")
struct V4Tests {
    @Test("Student's t quantiles match published tables", arguments: [(0.9, 2.0, 1.886), (0.9, 10.0, 1.372), (0.975, 5.0, 2.571)])
    func studentT(p: Double, dof: Double, expected: Double) {
        close(Special.studentTQuantile(p, dof), expected, 1e-3)
    }

    @Test("pooled series are tested on their centres")
    func pooledCentre() throws {
        let offset = [Point(x: 30, y: 30), Point(x: 34, y: 27), Point(x: 28, y: 33)]
        let list = offset.map { c in [Point(x: c.x + 15, y: c.y), Point(x: c.x - 15, y: c.y), Point(x: c.x, y: c.y + 15), Point(x: c.x, y: c.y - 15)] }
        let pooled = pooledCentreTest(list)
        #expect(pooled.series == 3)
        #expect(pooled.significant)
        #expect(pooled.prediction == nil)
        #expect(pooledCentreTest(Array(list.prefix(2))).kind == .tooFew)
        // A one-shot series has no centre to speak of and is left out.
        #expect(pooledCentreTest(Array(list.prefix(2)) + [[Point(x: 1, y: 1)]]).kind == .tooFew)
    }

    @Test("the score check reads as one plain sentence about the nearest line", arguments: [
        (Point(x: 52.79, y: 0), 5.6, "Rör 9-linjen"),
        (Point(x: 0, y: 27.79), 5.6, "Rör 10-linjen"),
        (Point(x: 0, y: 27.9), 5.6, "0,1 mm från 10-linjen"),
        (Point(x: 52.81, y: 0), 5.6, "0,01 mm från 9-linjen"),
        (Point(x: 60, y: 0), 9.0, "5,2 mm från 9-linjen"),
        (Point(x: 0, y: 10), 5.6, "17,8 mm innanför 10-linjen"),
        (Point(x: 0, y: 260), 5.6, "7,2 mm från 1-linjen"),
    ])
    func scoreCheckReading(point: Point, caliber: Double, reading: String) {
        #expect(edgeMargins(point, caliber: caliber).reading == reading)
    }
}
