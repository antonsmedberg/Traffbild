// The centre cards' outlines: each has the size and corner cuts SPEC.md gives, goes round
// counter-clockwise, and tells a point on the card from one in a cut corner.

import CoreGraphics
import Testing
import TraffbildCore
@testable import TraffbildBoard

@Suite("The centre cards")
struct BoardSheetTests {
    @Test("each card's outline has the size, cuts and tabs SPEC.md gives, going round counter-clockwise", arguments: BoardSheet.allCases)
    func outline(sheet: BoardSheet) {
        let points = sheet.outline
        // Twice the signed area (shoelace): positive when counter-clockwise.
        let doubled = zip(points, points.dropFirst() + points.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
        let (w, h, c, r) = (sheet.size.width, sheet.size.height, sheet.chamfer, sheet.tab)
        // The rectangle, less four corner triangles, plus four half-round tabs (their 24 chords
        // fall short of the arc by about 0.3 %).
        let expected = w * h - 4 * c * c / 2 + 4 * .pi * r * r / 2 * 0.997
        #expect(doubled > 0, "\(sheet.name) goes round clockwise")
        #expect(abs(doubled / 2 - expected) < 1, "\(sheet.name) covers \(doubled / 2) mm², not \(expected)")
        let xs = points.map(\.x), ys = points.map(\.y)
        #expect(xs.min() == -w / 2 && xs.max() == w / 2 && ys.min() == -h / 2 && ys.max() == h / 2)
    }

    @Test("a point in a cut corner is off the card; one on SPORTEC's tab is on it")
    func contains() {
        for sheet in BoardSheet.allCases {
            let corner = Point(x: sheet.size.width / 2 - 3, y: sheet.size.height / 2 - 3)
            #expect(sheet.contains(corner) == (sheet.chamfer == 0), "\(sheet.name), 3 mm in from the corner")
            #expect(sheet.contains(.zero))
            #expect(!sheet.contains(Point(x: 0, y: sheet.size.height / 2 + 1)))
        }
        // SPORTEC's cut runs 25.5 mm in from the corner along its diagonal; the tab reaches 7.5 mm back out.
        let onTab = 36 / 2.0.squareRoot() - 5
        #expect(BoardSheet.sportec.contains(Point(x: 127 - onTab / 2.0.squareRoot(), y: 130 - onTab / 2.0.squareRoot())))
        #expect(!BoardSheet.kruegerOrange.contains(Point(x: 127.5 - 30 / 2.0.squareRoot(), y: 130 - 30 / 2.0.squareRoot())))
    }
}
