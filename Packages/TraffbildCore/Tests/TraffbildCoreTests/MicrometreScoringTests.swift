// The ISSF rule in whole micrometres (docs/MVP.md, "Score with the ISSF rule"): with
// x = d - r_g, a 10 when x <= 0, otherwise max(0, 10 - (x - 1) div 25 000); an inner ten
// when x <= 12 500. Every ring edge for both gauges, from all round the target.

import Foundation
import Testing
@testable import TraffbildCore

@Suite("Scoring in whole micrometres")
struct MicrometreScoringTests {
    /// A hole whose centre is `micrometres` from the target centre, `degrees` clockwise from
    /// 12 o'clock, its coordinates written to a nanometre as a measured hole's would be.
    private func hole(at micrometres: Int, degrees: Double) -> Point {
        let d = Double(micrometres) / 1000
        let a = degrees * .pi / 180
        return Point(x: (d * sin(a) * 1e6).rounded() / 1e6, y: (d * cos(a) * 1e6).rounded() / 1e6)
    }

    @Test("a gauge touching a ring's edge scores that ring, a micrometre further out the next, from any direction",
          arguments: [(5.6, 2_800), (9.0, 4_825)], [1, 2, 5, 33, 45, 90, 137, 200, 271, 359] as [Double])
    func ringEdges(calibre: (caliber: Double, gauge: Int), degrees: Double) {
        let (caliber, gauge) = calibre
        for value in 1...10 {
            let edge = (11 - value) * 25_000 + gauge
            #expect(scoreShot(hole(at: edge, degrees: degrees), caliber: caliber).value == value,
                    "on the \(value) edge at \(degrees)°, calibre \(caliber)")
            #expect(scoreShot(hole(at: edge - 1, degrees: degrees), caliber: caliber).value == value)
            #expect(scoreShot(hole(at: edge + 1, degrees: degrees), caliber: caliber).value == value - 1,
                    "a micrometre past the \(value) edge at \(degrees)°, calibre \(caliber)")
        }
    }

    @Test("the inner ten ends 12,5 mm past the gauge, the centre is a ten, and past the 1 ring is a miss",
          arguments: [(5.6, 2_800), (9.0, 4_825)])
    func innerTenCentreAndMiss(caliber: Double, gauge: Int) {
        #expect(scoreShot(hole(at: 12_500 + gauge, degrees: 30), caliber: caliber).innerTen)
        #expect(!scoreShot(hole(at: 12_501 + gauge, degrees: 30), caliber: caliber).innerTen)
        let centre = scoreShot(.zero, caliber: caliber)
        #expect(centre.value == 10 && centre.innerTen)
        #expect(scoreShot(hole(at: 250_000 + gauge, degrees: 210), caliber: caliber).value == 1)
        #expect(scoreShot(hole(at: 250_001 + gauge, degrees: 210), caliber: caliber).value == 0)
        #expect(scoreShot(Point(x: 0, y: 400), caliber: caliber).value == 0)
    }

    @Test("the rule as integers: 10 up to x = 25 000, then one point less per 25 000, never below 0")
    func integerRule() {
        let table = [(-3_000, 10), (0, 10), (1, 10), (25_000, 10), (25_001, 9), (50_000, 9), (50_001, 8),
                     (225_000, 2), (225_001, 1), (250_000, 1), (250_001, 0), (1_000_000, 0)]
        for (x, value) in table {
            #expect(scoreValue(micrometresPastGauge: x) == value, "x = \(x) µm")
        }
    }

    @Test("away from the edges the micrometre rule and the millimetre arithmetic agree (seeded)")
    func agreesAwayFromEdges() {
        var random = SeededRandom(seed: 2026)
        for _ in 0..<20_000 {
            let point = Point(x: random.next(in: -270, 270), y: random.next(in: -270, 270))
            for caliber in [5.6, 9.0] {
                let past = point.radius - gauge(for: caliber) / 2
                let nearest = (1...10).map { abs(past - ringRadius($0)) }.min() ?? 1
                guard nearest > 0.002 else { continue }
                let byMillimetres = (1...10).reversed().first { past <= ringRadius($0) } ?? 0
                #expect(scoreShot(point, caliber: caliber).value == byMillimetres, "seed 2026: \(point), calibre \(caliber)")
            }
        }
    }
}
