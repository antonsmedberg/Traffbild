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

    @Test("the scoreboard keeps its layout on a 375 and a 440 pt iPhone at the default text size, and grows at AX5",
          arguments: [DesignVariants.Variant.a, .b])
    func scoreboardFits(variant: DesignVariants.Variant) {
        func size(width: Double, type: DynamicTypeSize) -> CGSize {
            let board = ScoreboardView(cells: [StripCell(value: 9, innerTen: false, checkWithGauge: false),
                                               StripCell(value: 10, innerTen: true, checkWithGauge: true, decimal: 10.6)],
                                       sessionTotal: 182, innerTens: 3)
                .environment(\.designVariants, DesignVariants(score: variant))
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

    @Test("Skjut's bottom row keeps its four controls on one row, at least 44 pt tall, on a 375 and a 440 pt iPhone, and wraps at AX5")
    func bottomRowFits() {
        let recorder = SessionRecorder(DemoData.laneNineteen)
        func height(width: Double, type: DynamicTypeSize) -> Double {
            let row = ShootControls(recorder: recorder, caliber: 5.6, selected: nil, undo: {}, flag: { _ in }, toggleSeries: {}, openCard: {})
                .dynamicTypeSize(type)
            return UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: width, height: 2000)).height
        }
        let narrow = height(width: Self.cardWidths[0], type: .large)
        let wide = height(width: Self.cardWidths[1], type: .large)
        #expect(narrow >= 44, "the row is \(narrow) pt tall")
        // Two rows would be two controls tall and the space between them.
        #expect(narrow < 2 * 44 && abs(narrow - wide) < 0.5, "the row is \(narrow) pt tall at 343 pt, \(wide) pt at 408 pt")
        let largest = height(width: Self.cardWidths[0], type: .accessibility5)
        #expect(largest > 2 * narrow, "at AX5 the controls are \(largest) pt tall, at the default size \(narrow) pt")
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
