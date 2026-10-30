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

    /// The width a card gets on Skjut on a 375 and on a 440 pt wide iPhone: the screen less its margins.
    static let cardWidths = [375 - 2 * Space.two, 440 - 2 * Space.two]

    @Test("the scoreboard keeps its layout on a 375 and a 440 pt iPhone at the default text size, and grows at AX5")
    func scoreboardFits() {
        func size(width: Double, type: DynamicTypeSize) -> CGSize {
            let board = ScoreboardView(cells: [StripCell(value: 9, innerTen: false, checkWithGauge: false),
                                               StripCell(value: 10, innerTen: true, checkWithGauge: true, decimal: 10.6)],
                                       sessionTotal: 182, innerTens: 3)
                .dynamicTypeSize(type)
            return UIHostingController(rootView: board).sizeThatFits(in: CGSize(width: width, height: 2000))
        }
        let narrow = size(width: Self.cardWidths[0], type: .large)
        let wide = size(width: Self.cardWidths[1], type: .large)
        #expect(abs(narrow.height - wide.height) < 0.5, "the scoreboard is \(narrow.height) pt tall at 343 pt, \(wide.height) pt at 408 pt")
        #expect(narrow.width <= Self.cardWidths[0] + 0.5, "the scoreboard needs \(narrow.width) pt at 343 pt")
        let largest = size(width: Self.cardWidths[0], type: .accessibility5)
        #expect(largest.width <= Self.cardWidths[0] + 0.5, "at AX5 the scoreboard needs \(largest.width) pt at 343 pt")
        #expect(largest.height > narrow.height * 1.5, "at AX5 the scoreboard is \(largest.height) pt tall, at the default size \(narrow.height) pt")
    }

    @Test("Skjut's controls keep one row of the accessory's height in it on a 375 and a 440 pt iPhone, at every text size up to AX5")
    func bottomRowFits() {
        let recorder = SessionRecorder(DemoData.laneNineteen)
        func size(width: Double, type: DynamicTypeSize, ideal: Bool = false) -> CGSize {
            let controls = ShootControls(recorder: recorder, caliber: 5.6, selected: nil, placement: .expanded, undo: {}, flag: { _ in },
                                         toggleSeries: {}, openCard: {})
                .dynamicTypeSize(type)
            let host = ideal ? UIHostingController(rootView: AnyView(controls.fixedSize())) : UIHostingController(rootView: AnyView(controls))
            return host.sizeThatFits(in: CGSize(width: width, height: 2000))
        }
        // The accessory spans the tab bar: the screen less about 41 pt (measured on the 402 pt simulator).
        for width in [375 - 41.0, 440 - 41.0] {
            // At the default size the row needs no more than the width, so the smallest of the
            // sizes it tries always fits.
            let needed = size(width: width, type: .large, ideal: true).width
            #expect(needed <= width, "at the default size the controls need \(needed) pt, and get \(width) pt")
            let row = size(width: width, type: .large).height
            #expect(row >= 44 && row < 2 * 44, "at \(width) pt the controls are \(row) pt tall")
            // Larger text grows only as far as the accessory's one height holds: the row stays as tall.
            for type in [DynamicTypeSize.xxxLarge, .accessibility1, .accessibility5] {
                let grown = size(width: width, type: type).height
                #expect(abs(grown - row) < 0.5, "at \(type) and \(width) pt the controls are \(grown) pt tall, at the default size \(row) pt")
            }
        }
    }

    @Test("secondary text, hairlines and small orange text stand out more against the ground with Increase Contrast", arguments: [
        UIUserInterfaceStyle.light, .dark,
    ])
    func increasedContrast(style: UIUserInterfaceStyle) {
        func resolved(_ color: Color, high: Bool) -> UIColor {
            UIColor(color).resolvedColor(with: UITraitCollection { traits in
                traits.userInterfaceStyle = style
                traits.accessibilityContrast = high ? .high : .normal
            })
        }
        let ground = resolved(Palette.ground, high: false)
        for (name, color) in [("muted", Palette.muted), ("line", Palette.line), ("accentText", Palette.accentText)] {
            let normal = contrast(resolved(color, high: false), ground)
            let high = contrast(resolved(color, high: true), ground)
            #expect(high > normal * 1.2, "\(name): \(high):1 with Increase Contrast, \(normal):1 without")
        }
    }

    /// WCAG's contrast ratio.
    private func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        func luminance(_ color: UIColor) -> Double {
            var rgb: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            color.getRed(&rgb.0, green: &rgb.1, blue: &rgb.2, alpha: &rgb.3)
            let linear = [rgb.0, rgb.1, rgb.2].map { c in c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (high, low) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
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
