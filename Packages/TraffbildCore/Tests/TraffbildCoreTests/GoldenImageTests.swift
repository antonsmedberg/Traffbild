// The photo pipeline on every golden case in Resources/GoldenImages, on every test run: the
// black disk found without a hint, every hole the finder can see found within the MVP's
// 0,3 mm of its reference and scoring the same, and nothing else found. A case is a photo
// with its reference holes or a drawn target; the reference says whether it was checked
// with a gauge. The two range photos' references are the web project's fits, not checked.

import CoreImage
import Foundation
import Testing
@testable import TraffbildCore

struct GoldenCase: Decodable, Sendable, CustomTestStringConvertible {
    struct Hole: Decodable, Sendable {
        let x: Double
        let y: Double
        /// False for a hole the finder cannot see, such as one on a printed figure (placed by hand).
        let found: Bool
    }

    /// A target to draw instead of a photo (`SyntheticTarget`).
    struct Drawn: Decodable, Sendable {
        let mmPerPixel: Double
        let width: Int
        let height: Int
        let offset: [Double]
        let turn: Double
        let blur: Double
        let noise: Double
        let seed: UInt32
    }

    let title: String
    /// A photo in Resources/Photos, without its extension.
    let photo: String?
    let drawn: Drawn?
    /// Bullet diameter, mm.
    let caliber: Double
    /// Where the holes' positions come from.
    let reference: String
    let gaugeChecked: Bool
    let holes: [Hole]
    /// Why some hole of this case is outside the budget, until the pipeline is better.
    let knownIssue: String?

    var testDescription: String { title }

    /// Every case, in name order.
    static func all() throws -> [GoldenCase] {
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Resources/GoldenImages") ?? []
        return try urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { try JSONDecoder().decode(GoldenCase.self, from: Data(contentsOf: $0)) }
    }

    /// The case as the app reads a photo.
    func source(with context: CIContext) throws -> PhotoSource {
        if let photo {
            let url = try #require(Bundle.module.url(forResource: photo, withExtension: "jpg", subdirectory: "Resources/Photos"))
            return try PhotoSource(Data(contentsOf: url), with: context)
        }
        let drawn = try #require(drawn, "\(title): neither a photo nor a drawn target")
        let target = SyntheticTarget(holes: holes.map { Point(x: $0.x, y: $0.y) }, caliber: caliber, mmPerPixel: drawn.mmPerPixel,
                                     width: drawn.width, height: drawn.height,
                                     offset: CGPoint(x: drawn.offset[0], y: drawn.offset[1]), turn: drawn.turn, blur: drawn.blur,
                                     noise: drawn.noise, seed: drawn.seed)
        return try PhotoSource(try target.png(with: context), with: context)
    }
}

@Suite("Golden images", .serialized)
struct GoldenImageTests {
    @Test("the golden cases are all there: the two range photos and three drawn targets")
    func cases() throws {
        let cases = try GoldenCase.all()
        #expect(cases.filter { $0.photo != nil }.count == 2)
        #expect(cases.filter { $0.drawn != nil }.count == 3)
        #expect(cases.filter { !$0.gaugeChecked }.allSatisfy { $0.reference.contains("not gauge-checked") })
    }

    @Test("every hole the finder can see is found within 0,3 mm and scores the same, and nothing else is found",
          arguments: try GoldenCase.all())
    func golden(_ golden: GoldenCase) throws {
        let context = CIContext()
        let source = try golden.source(with: context)
        let hint = try #require(findBlackDisk(in: source.raw), "\(golden.title): no black disk")
        let analysis = try PhotoAnalysis(source, hint: hint, caliber: golden.caliber, with: context)
        let expected = golden.holes.filter(\.found)
        #expect(analysis.holes.count == expected.count,
                "\(golden.title): found \(analysis.holes.count) holes, \(expected.count) expected: \(analysis.holes.map { ($0.x, $0.y) })")
        var misses: [(truth: Point, miss: Double)] = []
        for hole in expected {
            let truth = Point(x: hole.x, y: hole.y)
            let found = try #require(analysis.holes.min { hypot($0.x - truth.x, $0.y - truth.y) < hypot($1.x - truth.x, $1.y - truth.y) })
            #expect(found.shot.scored(caliber: golden.caliber).value == scoreShot(truth, caliber: golden.caliber).value,
                    "\(golden.title): the hole at (\(truth.x), \(truth.y)) scores differently")
            misses.append((truth, hypot(found.x - truth.x, found.y - truth.y)))
        }
        let withinBudget = {
            for (truth, miss) in misses {
                #expect(miss <= 0.3, "\(golden.title): the hole at (\(truth.x), \(truth.y)) was found \(miss) mm away")
            }
        }
        if let known = golden.knownIssue {
            withKnownIssue(Comment(rawValue: known), withinBudget)
        } else {
            withinBudget()
        }
    }
}
