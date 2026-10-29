// From a photo to scored holes: find the black disk, straighten the card, find what
// looks like holes and fit each one.

import CoreGraphics
import CoreImage
import Foundation
import os

/// The photo pipeline's log, and its stages as signpost intervals for Instruments: Load
/// photo, Straighten, Find holes and Fit holes, inside Read photo.
let photoLog = Logger(subsystem: "com.antonsmedberg.traffbild", category: "photo")
let photoSignposter = OSSignposter(logger: photoLog)

/// A photo ready to read: scaled to a workable size, with its pixels and when it was taken.
public struct PhotoSource: Sendable {
    public let image: CIImage
    public let raw: Bitmap
    /// From the photo's EXIF; nil when it has none.
    public let date: Date?

    public init(_ data: Data, with context: CIContext) throws {
        let interval = photoSignposter.beginInterval("Load photo")
        defer { photoSignposter.endInterval("Load photo", interval) }
        image = limited(try loadPhoto(data))
        let raw = try pixels(of: image, with: context)
        self.raw = raw
        date = photoDate(data)
        photoLog.debug("Loaded a photo of \(raw.width) x \(raw.height) pixels")
    }
}

/// `count` centres for a patch's points (mm) by k-means, seeded with points far apart.
func clusterCentres(_ points: [Point], count: Int) -> [Point] {
    guard let first = points.first, count > 1 else { return points.isEmpty ? [] : [mean(points)] }
    var centres = [first]
    while centres.count < count {
        let next = points.max { a, b in
            centres.map { hypot($0.x - a.x, $0.y - a.y) }.min()! < centres.map { hypot($0.x - b.x, $0.y - b.y) }.min()!
        }!
        centres.append(next)
    }
    for _ in 0..<15 {
        var sums = [(x: Double, y: Double, n: Double)](repeating: (0, 0, 0), count: count)
        for p in points {
            let k = (0..<count).min { hypot(centres[$0].x - p.x, centres[$0].y - p.y) < hypot(centres[$1].x - p.x, centres[$1].y - p.y) }!
            sums[k] = (sums[k].x + p.x, sums[k].y + p.y, sums[k].n + 1)
        }
        centres = sums.enumerated().map { $0.element.n > 0 ? Point(x: $0.element.x / $0.element.n, y: $0.element.y / $0.element.n) : centres[$0.offset] }
    }
    return centres
}

private func mean(_ points: [Point]) -> Point {
    Point(x: points.reduce(0) { $0 + $1.x } / Double(points.count), y: points.reduce(0) { $0 + $1.y } / Double(points.count))
}

/// A photo read: the straightened card and the holes found in it.
public struct PhotoAnalysis: Sendable {
    public let hint: PhotoHint
    public let measurement: PhotoMeasurement
    public let holes: [HoleFit]

    /// Straightens the photo round the black disk at `hint` and fits every hole found.
    public init(_ source: PhotoSource, hint: PhotoHint, caliber: Double, with context: CIContext) throws {
        let interval = photoSignposter.beginInterval("Read photo")
        defer { photoSignposter.endInterval("Read photo", interval) }
        self.hint = hint
        let rectified = try rectify(source.image, raw: source.raw, hint: hint, with: context)
        measurement = PhotoMeasurement(rectified, caliber: caliber)
        let holes = measurement.findHoles()
        self.holes = holes
        photoLog.debug("Read a photo: \(holes.count) holes")
    }
}

extension PhotoMeasurement {
    /// Below this many mm² a patch of change is a speck, not a hole.
    static let smallestPatch = 3.0

    private func millimetres(_ i: Int) -> Point {
        let c = Double(rectified.card.width) / 2, ppm = rectified.pixelsPerMM
        return Point(x: (Double(i % rectified.card.width) + 0.5 - c) / ppm, y: -(Double(i / rectified.card.width) + 0.5 - c) / ppm)
    }

    /// Patches that break the print's symmetry, as places to fit a hole (mm, y up). The
    /// figures are left out (a hole on one is placed by hand). On range photos a hole
    /// changes 0.35-0.8 of its own area and spans about its diameter, so a patch as big or
    /// as long as several holes is split into that many by k-means, seeded with points far apart.
    public func candidates() -> [Point] {
        let w = rectified.card.width, ppm = rectified.pixelsPerMM, c = Double(w) / 2
        let contrast = rectified.cardLevel - rectified.ink
        // A hole differs from its ring by a quarter of the ink-to-card contrast or more.
        let threshold = min(1, max(25, 0.25 * contrast) / (0.5 * contrast))
        let limit = 126 * ppm
        var marked = [Bool](repeating: false, count: w * w)
        for i in 0..<(w * w) where evidence[i] > threshold || (threshold >= 1 && evidence[i] >= 1) {
            let dx = Double(i % w) + 0.5 - c, dy = Double(i / w) + 0.5 - c
            let r = hypot(dx, dy)
            guard r <= limit, !onFigure(radius: r / ppm, angle: atan2(dy, dx), half: 7.5) else { continue }
            marked[i] = true
        }
        let single = Double.pi * caliber * caliber / 4
        var found: [Point] = []
        for members in groups(marked, width: w, pixelsPerMM: ppm, joinMM: 1) {
            let area = Double(members.count) / (ppm * ppm)
            guard area >= Self.smallestPatch else { continue }
            let points = members.map(millimetres)
            let xs = points.map(\.x), ys = points.map(\.y)
            let extent = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
            let count = min(6, max(1, Int((area / (0.6 * single)).rounded()), min(Int(area / (0.25 * single)), Int((extent / (1.1 * caliber)).rounded()))))
            found += clusterCentres(points, count: count)
        }
        return found
    }

    /// The holes in the photo: every candidate fitted, the ones that found too little or
    /// landed on another hole dropped, and the rest fitted again together.
    public func findHoles() -> [HoleFit] {
        let interval = photoSignposter.beginInterval("Find holes")
        defer { photoSignposter.endInterval("Find holes", interval) }
        let first = fit(candidates()).filter { $0.method == .fit }
        var kept: [HoleFit] = []
        for hole in first.sorted(by: { $0.score > $1.score })
        where !kept.contains(where: { hypot($0.fitted.x - hole.fitted.x, $0.fitted.y - hole.fitted.y) < 0.5 * caliber }) {
            kept.append(hole)
        }
        return fit(kept.map(\.fitted)).filter { $0.method == .fit }
    }
}
