// The photo pipeline on targets drawn with holes at known places: the black disk found
// without a hint, the card straightened, and every hole found, fitted and scored where it
// was drawn.

import CoreImage
import Foundation
import Testing
@testable import TraffbildCore

@Suite("Synthetic targets", .serialized)
struct SyntheticTargetTests {
    /// Near the centre, across the 10's white line, in the 9 and the 8 of the black, and
    /// two in the white: clear of the figures and of each other, and for either calibre at
    /// least 1,1 mm from a ring's edge, so a hole found near where it was drawn scores the same.
    static let holes = [
        Point(x: 3.1, y: -2.2), Point(x: -15.4, y: 19.9), Point(x: 41.3, y: 30.2),
        Point(x: -58.6, y: -44.1), Point(x: 78.2, y: -71.5), Point(x: -83.5, y: 83),
    ]

    static let targets = [
        SyntheticTarget(holes: holes),
        SyntheticTarget(holes: holes, caliber: 9, mmPerPixel: 0.4, width: 1400, height: 1100, offset: CGPoint(x: -60, y: 35), turn: 0.05,
                        blur: 1.2, noise: 6, seed: 7),
    ]

    @Test("a hole near the centre is fitted where it was drawn, on a card drawn straight",
          arguments: [(5.6, 2.0), (5.6, 3.8), (9.0, 3.8), (9.0, 6.0)])
    func nearTheCentre(caliber: Double, distance: Double) throws {
        let pixelsPerMM = 8.0, size = 2240
        let truth = Point(x: distance * cos(1.1), y: distance * sin(1.1))
        let target = SyntheticTarget(holes: [truth], caliber: caliber, mmPerPixel: 1 / pixelsPerMM, width: size, height: size, blur: 3, noise: 0)
        let card = try target.bitmap(with: CIContext())
        let middle = CGPoint(x: Double(size) / 2, y: Double(size) / 2)
        let (ink, cardLevel) = levels(card, around: middle, radius: Target.blackRadius * pixelsPerMM)
        let rectified = Rectified(card: card, ink: ink, cardLevel: cardLevel, pixelsPerMM: pixelsPerMM, residual: (dx: 0, dy: 0), rms: 0,
                                  sourcePixelsPerMM: pixelsPerMM, edgeRMS: 0)
        let fit = try #require(PhotoMeasurement(rectified, caliber: caliber).fit([truth]).first)
        let miss = hypot(fit.x - truth.x, fit.y - truth.y)
        #expect(miss <= 0.3, "a \(caliber) mm hole \(distance) mm from the centre was fitted \(miss) mm away")
    }

    @Test("the black disk is found where it was drawn, and every hole and no other, each scoring what it was drawn to score",
          arguments: targets)
    func roundTrip(target: SyntheticTarget) throws {
        let context = CIContext()
        let source = try PhotoSource(try target.png(with: context), with: context)
        let hint = try #require(findBlackDisk(in: source.raw))
        let radius = Target.blackRadius / target.mmPerPixel
        #expect(hypot(hint.centre.x - target.centrePixel.x, hint.centre.y - target.centrePixel.y) < 0.1 * radius)
        #expect(abs(hint.radius / radius - 1) < 0.2)
        let analysis = try PhotoAnalysis(source, hint: hint, caliber: target.caliber, with: context)
        #expect(analysis.holes.count == target.holes.count, "found \(analysis.holes.map { ($0.x, $0.y) })")
        var misses: [(truth: Point, miss: Double)] = []
        for truth in target.holes {
            let found = try #require(analysis.holes.min { hypot($0.x - truth.x, $0.y - truth.y) < hypot($1.x - truth.x, $1.y - truth.y) })
            #expect(found.shot.scored(caliber: target.caliber).value == scoreShot(truth, caliber: target.caliber).value,
                    "the hole at (\(truth.x), \(truth.y)), found at (\(found.x), \(found.y))")
            misses.append((truth, hypot(found.x - truth.x, found.y - truth.y)))
        }
        // Every centre within the MVP's 0,3 mm budget.
        for (truth, miss) in misses {
            #expect(miss <= 0.3, "seed \(target.seed): the hole at (\(truth.x), \(truth.y)) was found \(miss) mm away")
        }
    }
}
