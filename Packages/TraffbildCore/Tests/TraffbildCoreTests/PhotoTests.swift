// The photo pipeline on two range photos: from the hint files' starting points it must
// reproduce every shot of data/fits within 0.5 mm, and the automatic path (black disk
// found without a hint, holes found without confirmed shots) must find the same holes.

import CoreImage
import Foundation
import Testing
@testable import TraffbildCore

/// data/photos/<name>.json: where the black disk is roughly and the shots confirmed by eye.
struct HintFile: Decodable {
    struct Hint: Decodable {
        let centre: [Double]
        let radius: Double
    }

    struct Confirmed: Decodable {
        let x: Double
        let y: Double
    }

    let hint: Hint
    let caliber: Double
    let shots: [Confirmed]
}

/// data/fits/<name>.json: the fitted shots.
struct FitFile: Decodable {
    struct Fitted: Decodable {
        let x: Double
        let y: Double
        let sd: Double
        let method: String
    }

    let shots: [Fitted]
}

struct Fixture {
    let name: String
    let hints: HintFile
    let fits: FitFile
    let source: PhotoSource

    init(_ name: String, context: CIContext) throws {
        self.name = name
        func url(_ folder: String, _ ext: String) throws -> URL {
            try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources/\(folder)"))
        }
        hints = try JSONDecoder().decode(HintFile.self, from: Data(contentsOf: url("Hints", "json")))
        fits = try JSONDecoder().decode(FitFile.self, from: Data(contentsOf: url("Fits", "json")))
        source = try PhotoSource(Data(contentsOf: url("Photos", "jpg")), with: context)
    }

    var hint: PhotoHint { PhotoHint(centre: CGPoint(x: hints.hint.centre[0], y: hints.hint.centre[1]), radius: hints.hint.radius) }
}

@Suite("Photo pipeline", .serialized)
struct PhotoTests {
    static let photos = ["range-f-lane19", "range-c-lane9-close"]

    @Test("from the confirmed shots, every fitted shot lands within 0.5 mm of data/fits", arguments: photos)
    func reproducesFits(name: String) throws {
        let context = CIContext()
        let fixture = try Fixture(name, context: context)
        let rectified = try rectify(fixture.source.image, raw: fixture.source.raw, hint: fixture.hint, with: context)
        let measurement = PhotoMeasurement(rectified, caliber: fixture.hints.caliber)
        let fitted = measurement.fit(fixture.hints.shots.map { Point(x: $0.x, y: $0.y) })
        #expect(fitted.count == fixture.fits.shots.count)
        for (k, (ours, theirs)) in zip(fitted, fixture.fits.shots).enumerated() {
            let miss = hypot(ours.x - theirs.x, ours.y - theirs.y)
            #expect(miss <= 0.5, "\(name) shot \(k + 1): (\(ours.x), \(ours.y)) is \(miss) mm from (\(theirs.x), \(theirs.y))")
            #expect(ours.method.rawValue == theirs.method, "\(name) shot \(k + 1)")
        }
    }

    @Test("the black disk is found without a hint, and the holes without confirmed shots", arguments: photos)
    func findsHolesUnaided(name: String) throws {
        let context = CIContext()
        let fixture = try Fixture(name, context: context)
        let hint = try #require(findBlackDisk(in: fixture.source.raw))
        #expect(hypot(hint.centre.x - fixture.hint.centre.x, hint.centre.y - fixture.hint.centre.y) < 0.1 * fixture.hint.radius)
        #expect(abs(hint.radius / fixture.hint.radius - 1) < 0.2)
        let analysis = try PhotoAnalysis(fixture.source, hint: hint, caliber: fixture.hints.caliber, with: context)
        // Holes on a printed figure are placed by hand; every other one is found and fitted.
        for (k, theirs) in fixture.fits.shots.enumerated() where theirs.method == "fit" {
            let nearest = analysis.holes.map { hypot($0.x - theirs.x, $0.y - theirs.y) }.min() ?? .infinity
            #expect(nearest <= 0.5, "\(name) shot \(k + 1) found \(nearest) mm away")
        }
    }
}
