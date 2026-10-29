// Views whose fault shows only once they are laid out or drawn: rendered or measured in the
// app on a simulator.

import SwiftUI
import Testing
@testable import Traffbild

@MainActor
@Suite("Views")
struct ViewTests {
    /// The pixels of `view`, drawn at one pixel per point in light mode, row by row as RGBA.
    private func pixels(of view: some View, width: Double) throws -> (data: [UInt8], width: Int, height: Int) {
        let renderer = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, .light))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (data, image.width, image.height)
    }

    @Test("the series totals' bars stay inside their card")
    func barsInsideCard() throws {
        let below = 150
        let image = try pixels(of: VStack(spacing: 0) {
            SeriesTotals(series: DemoData.series())
            Color.clear.frame(height: Double(below))
        }, width: 360)
        // The bars are the chart's blue (#2A61CF): none of it in the space under the card.
        var blue = 0
        for row in (image.height - below)..<image.height {
            for column in 0..<image.width {
                let i = (row * image.width + column) * 4
                let (r, g, b, a) = (image.data[i], image.data[i + 1], image.data[i + 2], image.data[i + 3])
                if a > 200 && b > 150 && r < 110 && g < 150 { blue += 1 }
            }
        }
        #expect(blue == 0, "\(blue) blue pixels under the card")
    }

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
