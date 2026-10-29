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

    @Test("a hole is checked with the gauge within 150 µm of a ring's edge, or within twice its uncertainty",
          arguments: [(5.6, 2_800), (9.0, 4_825)])
    func checkWithGauge(calibre: (caliber: Double, gauge: Int)) {
        let (caliber, gauge) = calibre
        func check(_ past: Int, sd: Double = 0) -> Bool {
            Shot(hole(at: past + gauge, degrees: 120), sd: sd).scored(caliber: caliber).checkWithGauge
        }
        for edge in stride(from: 25_000, through: 250_000, by: 25_000) {
            #expect(check(edge) && check(edge - 150) && check(edge + 150), "within 150 µm of the edge at \(edge)")
            #expect(!check(edge - 151) && !check(edge + 151), "151 µm from the edge at \(edge)")
            #expect(check(edge + 200, sd: 0.1) && !check(edge + 201, sd: 0.1), "twice a 0,1 mm uncertainty")
        }
        #expect(!check(12_500), "the inner ten's edge is not a ring edge")
        #expect(!check(0) && !check(-2_000))
    }

    @Test("the training decimal: 10,9 at the most, 10,0 with the gauge on the 10 line, a tenth less per 2,5 mm")
    func trainingDecimal() {
        let table = [(-5_000, 10.9), (0, 10.9), (2_500, 10.9), (2_501, 10.8), (25_000, 10.0), (25_001, 9.9), (50_000, 9.0),
                     (250_000, 1.0), (272_500, 0.0), (275_000, 0.0), (300_000, 0.0)]
        for (past, decimal) in table {
            let shot = Shot(hole(at: past + 2_800, degrees: 75))
            #expect(shot.scored(caliber: 5.6).decimal == decimal, "x = \(past) µm")
        }
    }

    @Test("a miss is 0,0 as a training value, from the first micrometre past the 1-line")
    func missDecimal() {
        let one = Shot(hole(at: 250_000 + 2_800, degrees: 75)).scored(caliber: 5.6)
        let miss = Shot(hole(at: 250_001 + 2_800, degrees: 75)).scored(caliber: 5.6)
        #expect(one.value == 1 && one.decimal == 1.0)
        #expect(miss.value == 0 && miss.decimal == 0.0)
    }

    @Test("a training decimal reads the Swedish way, to a tenth", arguments: zip([9.4, 10.0, 10.9, 0.0], ["9,4", "10,0", "10,9", "0,0"]))
    func decimalText(decimal: Double, text: String) {
        #expect(tenths(decimal) == text)
    }
}
