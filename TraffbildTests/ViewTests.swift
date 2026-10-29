// Views whose fault shows only once they are laid out or drawn: rendered or measured in the
// app on a simulator.

import SwiftUI
import Testing
@testable import Traffbild

@MainActor
@Suite("Views")
struct ViewTests {
    @Test("the score strip keeps one row when every box holds an inner ten flagged for the gauge")
    func stripOneRow() {
        // As narrow as the strip gets on an iPhone, inside a sheet, at the default text size.
        func height(_ cells: [StripCell]) -> Double {
            UIHostingController(rootView: ScoreStrip(cells: cells)).sizeThatFits(in: CGSize(width: 342, height: 1000)).height
        }
        let plain = height(Array(repeating: StripCell(value: 9, innerTen: false, checkWithGauge: false), count: 5))
        let marked = height(Array(repeating: StripCell(value: 10, innerTen: true, checkWithGauge: true), count: 5))
        #expect(abs(marked - plain) < 0.5, "the marked strip is \(marked) pt tall, the plain one \(plain) pt")
    }

    @Test("a strip of ten keeps one row at the width it gets on Skjut, and wraps to two rows of five when it can't")
    func stripOfTen() {
        func height(_ cells: [StripCell], width: Double) -> Double {
            UIHostingController(rootView: ScoreStrip(cells: cells, slots: 10)).sizeThatFits(in: CGSize(width: width, height: 1000)).height
        }
        let tens = Array(repeating: StripCell(value: 10, innerTen: true, checkWithGauge: false), count: 10)
        let empty = height([], width: 370)
        #expect(abs(height(tens, width: 370) - empty) < 0.5, "ten shots don't fit one row at 370 pt")
        // Far too narrow for one row: two rows of boxes and the total, not four.
        let narrow = height(tens, width: 200)
        #expect(narrow > empty * 2.5 && narrow < empty * 3.5, "at 200 pt the strip is \(narrow) pt tall, one row \(empty) pt")
    }
}
