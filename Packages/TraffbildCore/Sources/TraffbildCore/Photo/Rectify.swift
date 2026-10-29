// Mapping a photo onto the target plane (scripts/photo.swift `rectify`): the black disk's
// ellipse back to a circle, levelled on the printed figures, the first-order perspective
// from the ring centres, then a plane-to-plane correction fitted to every printed ring.

import CoreGraphics
import CoreImage
import Foundation

/// How far the rectified print is turned (radians, clockwise on screen), from the
/// twelve white figures 7-9: the median angle between where each one's bright pixels
/// sit and where it belongs.
func figureTurn(_ card: Bitmap, pixelsPerMM: Double, threshold: Double) -> Double {
    let c = Double(card.width) / 2
    var angles: [Double] = []
    for distance in [37.5, 62.5, 87.5] {  // mid-ring of 9, 8 and 7
        for axis in [-Double.pi / 2, 0, Double.pi / 2, Double.pi] {
            let ex = c + distance * pixelsPerMM * cos(axis), ey = c + distance * pixelsPerMM * sin(axis)
            let half = Int(6 * pixelsPerMM)
            var sx = 0.0, sy = 0.0, n = 0.0
            for y in max(0, Int(ey) - half)..<min(card.height, Int(ey) + half) {
                for x in max(0, Int(ex) - half)..<min(card.width, Int(ex) + half) {
                    let (r, g, b) = card.rgb(x, y), high = max(r, g, b)
                    if card.luma(x, y) > threshold && (high - min(r, g, b)) / max(high, 1) < 0.3 {
                        sx += Double(x)
                        sy += Double(y)
                        n += 1
                    }
                }
            }
            guard n > 20 else { continue }
            angles.append(remainder(atan2(sy / n - c, sx / n - c) - axis, 2 * .pi))
        }
    }
    return angles.isEmpty ? 0 : angles.sorted()[angles.count / 2]
}

/// Where one printed ring really is in the rectified card: along rays from the frame
/// centre, the brightest (white line in the black) or darkest (ink line on the card)
/// point within 2.5 mm of its nominal radius, fitted to a circle. Offsets in mm, y down.
func ringCircle(_ card: Bitmap, radiusMM: Double, bright: Bool, pixelsPerMM: Double) -> (dx: Double, dy: Double, radius: Double, rays: Int)? {
    let c = Double(card.width) / 2
    var points: [CGPoint] = []
    for step in 0..<720 {
        let t = Double(step) * .pi / 360
        // Keep clear of the figures on the axes.
        if abs(remainder(t, .pi / 2)) * radiusMM < 8 { continue }
        var best: (r: Double, value: Double)?
        var samples: [Double] = []
        for r in stride(from: radiusMM - 2.5, through: radiusMM + 2.5, by: 0.125) {
            guard let l = card.luma(at: CGPoint(x: c + r * pixelsPerMM * cos(t), y: c + r * pixelsPerMM * sin(t))) else { continue }
            let value = bright ? l : -l
            samples.append(value)
            if best == nil || value > best!.value { best = (r, value) }
        }
        guard let peak = best, samples.count > 10 else { continue }
        let sorted = samples.sorted()
        guard peak.value - sorted[sorted.count / 2] > 25 else { continue }  // a line, not noise
        points.append(CGPoint(x: c + peak.r * pixelsPerMM * cos(t), y: c + peak.r * pixelsPerMM * sin(t)))
    }
    guard points.count > 100 else { return nil }
    var fit = circle(through: points)
    for _ in 0..<2 {
        let residuals = points.map { abs(hypot($0.x - fit.center.x, $0.y - fit.center.y) - fit.radius) }
        let median = residuals.sorted()[residuals.count / 2]
        points = zip(points, residuals).filter { $0.1 <= max(0.5 * pixelsPerMM, 3 * median) }.map(\.0)
        fit = circle(through: points)
    }
    return ((fit.center.x - c) / pixelsPerMM, (fit.center.y - c) / pixelsPerMM, fit.radius / pixelsPerMM, points.count)
}

/// The target's true centre in the rectified card (mm from the frame centre, y down).
/// Seen at an angle, a circle's image is shifted from the image of its centre by an
/// amount that grows with the radius squared, and the frame is centred on the black
/// disk (100 mm), so each ring's centre sits at c0 (1 - R² / 100²); c0 is fitted by
/// least squares over the rings that were found.
func trueCentre(_ card: Bitmap, pixelsPerMM: Double) -> (dx: Double, dy: Double) {
    var sw = 0.0, sx = 0.0, sy = 0.0
    for (radius, bright) in [(12.5, true), (25.0, true), (50.0, true), (75.0, true), (125.0, false)] {
        guard let ring = ringCircle(card, radiusMM: radius, bright: bright, pixelsPerMM: pixelsPerMM) else { continue }
        let w = 1 - radius * radius / (Target.blackRadius * Target.blackRadius)
        sw += w * w
        sx += w * ring.dx
        sy += w * ring.dy
    }
    return sw > 0 ? (sx / sw, sy / sw) : (0, 0)
}

/// A plane-to-plane correction from the first-order frame `a` to the true target plane
/// `t` (mm, y down): t = (S a + c) / (1 + g . a), a homography. S is symmetric: a turn
/// leaves the rings unchanged, so the figures fix it instead.
struct Refinement: Sendable {
    /// s1, s2, s3 (S = I + [[s1, s2], [s2, s3]]), c1, c2 (mm), g1, g2 (per metre).
    var p: [Double]

    static let identity = Refinement(p: [0, 0, 0, 0, 0, 0, 0])

    @inline(__always)
    func forward(_ a: (x: Double, y: Double)) -> (x: Double, y: Double) {
        let d = 1 + (p[5] * a.x + p[6] * a.y) / 1000
        return (((1 + p[0]) * a.x + p[1] * a.y + p[3]) / d, (p[1] * a.x + (1 + p[2]) * a.y + p[4]) / d)
    }

    /// The frame point that lands on target point `t`: (S - t g^T) a = t - c.
    @inline(__always)
    func inverse(_ t: (x: Double, y: Double)) -> (x: Double, y: Double) {
        let g = (p[5] / 1000, p[6] / 1000)
        let m00 = 1 + p[0] - t.x * g.0, m01 = p[1] - t.x * g.1
        let m10 = p[1] - t.y * g.0, m11 = 1 + p[2] - t.y * g.1
        let rx = t.x - p[3], ry = t.y - p[4]
        let det = m00 * m11 - m01 * m10
        return ((m11 * rx - m01 * ry) / det, (m00 * ry - m10 * rx) / det)
    }
}

/// Points on a printed ring in the frame (mm, y down), one per ray clear of the figures:
/// for a line, the centroid of its contrast within 1.5 mm of `radius`; for the black's
/// edge, where the profile crosses the level half-way between ink and card.
func ringPoints(_ card: Bitmap, radius: Double, pixelsPerMM: Double, ink: Double, paper: Double) -> [(x: Double, y: Double)] {
    let c = Double(card.width) / 2
    let inBlack = radius < Target.blackRadius
    var points: [(x: Double, y: Double)] = []
    var samples: [(r: Double, l: Double)] = []
    samples.reserveCapacity(61)
    for k in 0..<720 {
        let t = Double(k) / 720 * 2 * .pi
        if abs(remainder(t, .pi / 2)) < 12 * .pi / 180 { continue }
        let (ux, uy) = (cos(t), sin(t))
        samples.removeAll(keepingCapacity: true)
        for r in stride(from: radius - 1.5, through: radius + 1.5, by: 0.05) {
            guard let l = card.luma(at: CGPoint(x: c + r * ux * pixelsPerMM - 0.5, y: c + r * uy * pixelsPerMM - 0.5)) else { break }
            samples.append((r, l))
        }
        guard samples.count == 61 else { continue }
        var found: Double?
        if radius == Target.blackRadius {
            let mid = (ink + paper) / 2
            if let i = (1..<samples.count).first(where: { samples[$0 - 1].l < mid && samples[$0].l >= mid }),
               samples.prefix(10).allSatisfy({ $0.l < mid }), samples.suffix(10).allSatisfy({ $0.l >= mid }) {
                found = samples[i - 1].r + 0.05 * (mid - samples[i - 1].l) / (samples[i].l - samples[i - 1].l)
            }
        } else {
            let ends = (samples.prefix(8) + samples.suffix(8)).map(\.l).sorted()
            let base = ends[ends.count / 2]
            var area = 0.0, moment = 0.0
            for sample in samples {
                let excess = inBlack ? max(0, sample.l - base) : max(0, base - sample.l)
                area += excess
                moment += excess * sample.r
            }
            // A line is there when its contrast adds up to at least 0.08 mm of full ink-to-card contrast.
            if area * 0.05 > 0.08 * (paper - ink) { found = moment / area }
        }
        if let r = found { points.append((r * ux, r * uy)) }
    }
    return points
}

/// Fits the correction so each ring's points lie on one circle round the target centre:
/// the black's edge at exactly 100 mm, every other ring at a radius fitted along with it,
/// so the print's own radii can be read off. Gauss-Newton with numerical derivatives;
/// points more than 4 times the median residual away (holes, specks) are dropped.
func fitRefinement(_ sets: [(radius: Double, points: [(x: Double, y: Double)])]) -> (refinement: Refinement, radii: [Double], rms: Double, points: Int) {
    var params = Refinement.identity.p
    var radii = sets.map(\.radius)
    var active = sets.map(\.points)
    let free = sets.indices.filter { sets[$0].radius != Target.blackRadius }
    func residuals(_ p: [Double], _ radii: [Double]) -> [Double] {
        let h = Refinement(p: p)
        var out: [Double] = []
        for (k, points) in active.enumerated() {
            for a in points {
                let t = h.forward(a)
                out.append(hypot(t.x, t.y) - radii[k])
            }
        }
        return out
    }
    for iteration in 0..<15 {
        let r0 = residuals(params, radii)
        let n = 7 + free.count
        var columns: [[Double]] = (0..<7).map { j in
            var p = params
            let step = j == 3 || j == 4 ? 1e-4 : 1e-6
            p[j] += step
            return zip(residuals(p, radii), r0).map { ($0 - $1) / step }
        }
        for k in free {
            var column: [Double] = []
            for (set, points) in active.enumerated() { column += [Double](repeating: set == k ? -1 : 0, count: points.count) }
            columns.append(column)
        }
        var system = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
        for i in 0..<n {
            for j in 0..<n { system[i][j] = zip(columns[i], columns[j]).reduce(0) { $0 + $1.0 * $1.1 } }
            system[i][n] = -zip(columns[i], r0).reduce(0) { $0 + $1.0 * $1.1 }
        }
        guard let delta = solve(system) else { break }
        for j in 0..<7 { params[j] += delta[j] }
        for (i, k) in free.enumerated() { radii[k] += delta[7 + i] }
        if iteration % 3 == 2 {
            let h = Refinement(p: params)
            let all = active.enumerated().flatMap { k, points in points.map { abs(hypot(h.forward($0).x, h.forward($0).y) - radii[k]) } }
            let limit = max(0.12, 4 * all.sorted()[all.count / 2])
            active = active.enumerated().map { k, points in points.filter { abs(hypot(h.forward($0).x, h.forward($0).y) - radii[k]) <= limit } }
        }
    }
    let final = residuals(params, radii)
    let rms = (final.reduce(0) { $0 + $1 * $1 } / Double(max(1, final.count))).squareRoot()
    return (Refinement(p: params), radii, rms, final.count)
}

/// Draws the photo through the affine frame, the first-order perspective (`centre`) and
/// the plane correction (`refine`): every output pixel is a true target position. The output
/// is centred on the target, or on `offset` (mm, y down) for a window round a hole.
func straighten(_ photo: Bitmap, size: Int, affine: CGAffineTransform, centre: (dx: Double, dy: Double), pixelsPerMM: Double,
                refine: Refinement = .identity, offset: (x: Double, y: Double) = (0, 0)) -> Bitmap {
    var out = Bitmap(width: size, height: size)
    let toPhoto = affine.inverted()
    let half = Double(size) / 2
    let g = (x: centre.dx / 1e4, y: centre.dy / 1e4)
    let (width, height) = (photo.width, photo.height)
    // `Refinement.inverse` and `CGPoint.applying` written out, in the same order: this loop
    // runs once per output pixel, and a frame of a recording needs it every time.
    let r = refine.p
    let (rg0, rg1) = (r[5] / 1000, r[6] / 1000)
    let (ta, tb, tc, td, tx, ty) = (toPhoto.a, toPhoto.b, toPhoto.c, toPhoto.d, toPhoto.tx, toPhoto.ty)
    photo.data.withUnsafeBufferPointer { source in
        out.data.withUnsafeMutableBufferPointer { target in
            for row in 0..<size {
                let oy = (Double(row) + 0.5 - half) / pixelsPerMM + offset.y
                for col in 0..<size {
                    let ox = (Double(col) + 0.5 - half) / pixelsPerMM + offset.x
                    let m00 = 1 + r[0] - ox * rg0, m01 = r[1] - ox * rg1
                    let m10 = r[1] - oy * rg0, m11 = 1 + r[2] - oy * rg1
                    let rx = ox - r[3], ry = oy - r[4]
                    let det = m00 * m11 - m01 * m10
                    let t = (x: (m11 * rx - m01 * ry) / det, y: (m00 * ry - m10 * rx) / det)
                    let d = 1 + g.x * t.x + g.y * t.y
                    let ax = half + (t.x + centre.dx) / d * pixelsPerMM - 0.5, ay = half + (t.y + centre.dy) / d * pixelsPerMM - 0.5
                    let p = (x: ta * ax + tc * ay + tx, y: tb * ax + td * ay + ty)
                    // Bilinear RGBA, as Bitmap.rgba in the script.
                    let x0 = Int(p.x.rounded(.down)), y0 = Int(p.y.rounded(.down))
                    guard x0 >= 0, y0 >= 0, x0 + 1 < width, y0 + 1 < height else { continue }
                    let fx = p.x - Double(x0), fy = p.y - Double(y0)
                    let w0 = (1 - fx) * (1 - fy), w1 = fx * (1 - fy), w2 = (1 - fx) * fy, w3 = fx * fy
                    let i0 = (y0 * width + x0) * 4, i1 = i0 + 4, i2 = i0 + width * 4, i3 = i2 + 4
                    let o = (row * size + col) * 4
                    for c in 0..<4 {
                        var value = 0.0
                        value += Double(source[i0 + c]) * w0
                        value += Double(source[i1 + c]) * w1
                        value += Double(source[i2 + c]) * w2
                        value += Double(source[i3 + c]) * w3
                        target[o + c] = UInt8(min(255, max(0, value.rounded())))
                    }
                }
            }
        }
    }
    return out
}

/// A photo mapped onto the target plane: millimetres from the true target centre at
/// `pixelsPerMM`, `frame` mm across, level on the printed figures, with the perspective
/// corrected from the rings.
public struct Rectified: Sendable {
    public var card: Bitmap
    /// Median luma of the black and of the card just outside it.
    public let ink: Double
    public let cardLevel: Double
    public let pixelsPerMM: Double
    /// Where the rings still centre after the correction, mm (y down): the residual error.
    public let residual: (dx: Double, dy: Double)
    /// How far ring points sit off their fitted circles, mm RMS: the rectification's own error.
    public let rms: Double
    /// Pixels per mm in the photo itself, at the black's edge.
    public let sourcePixelsPerMM: Double
    /// How far the black's edge lies off its ellipse in the photo, mm RMS.
    public let edgeRMS: Double

    /// The frame's width in mm.
    public var frameMM: Double { Double(card.width) / pixelsPerMM }
}

/// Loads a photo with its orientation applied.
public func loadPhoto(_ data: Data) throws -> CIImage {
    guard let photo = CIImage(data: data, options: [.applyOrientationProperty: true]) else { throw PhotoError("Could not read the photo") }
    return photo
}

/// The photo scaled down so its longest side is at most `longest` pixels; range photos
/// hold 1.5-2.5 px/mm on the card and the card is read at 8, so more only costs memory.
public func limited(_ photo: CIImage, longest: Double = 3200) -> CIImage {
    let side = max(photo.extent.width, photo.extent.height)
    guard side > longest else { return photo }
    let scale = longest / side
    let scaled = photo.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    return scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.minX, y: -scaled.extent.minY))
}

/// The photo's pixels.
public func pixels(of photo: CIImage, with context: CIContext) throws -> Bitmap {
    try render(photo, photo.extent, with: context)
}

/// The affine frame that takes the black disk's ellipse in the photo (pixels, y down) back
/// to the 100 mm circle, turned by `turn`, in a `size`-pixel square at `pixelsPerMM`.
func diskFrame(_ e: PixelEllipse, turn: Double, pixelsPerMM: Double, size: Int) -> CGAffineTransform {
    CGAffineTransform(translationX: -e.center.x, y: -e.center.y)
        .concatenating(CGAffineTransform(rotationAngle: -e.angle))
        .concatenating(CGAffineTransform(scaleX: Target.blackRadius / e.a * pixelsPerMM, y: Target.blackRadius / e.b * pixelsPerMM))
        .concatenating(CGAffineTransform(rotationAngle: turn))
        .concatenating(CGAffineTransform(translationX: Double(size) / 2, y: Double(size) / 2))
}

/// The turn to start from: the photo's up as the card's up.
func uprightTurn(_ e: PixelEllipse) -> Double {
    let up = CGPoint(x: 0, y: -1).applying(CGAffineTransform(rotationAngle: -e.angle).concatenating(CGAffineTransform(scaleX: 1 / e.a, y: 1 / e.b)))
    return -Double.pi / 2 - atan2(up.y, up.x)
}

public func rectify(_ photo: CIImage, raw: Bitmap, hint: PhotoHint, pixelsPerMM: Double = 8, frame: Double = 280,
                    with context: CIContext) throws -> Rectified {
    let interval = photoSignposter.beginInterval("Straighten")
    defer { photoSignposter.endInterval("Straighten", interval) }
    let found = try blackEllipse(in: raw, hint: hint)
    let e = found.ellipse
    // The ellipse back to the 100 mm circle; the turn that remains comes from the figures.
    let size = Int(frame * pixelsPerMM)
    func map(_ turn: Double) -> CGAffineTransform {
        diskFrame(e, turn: turn, pixelsPerMM: pixelsPerMM, size: size)
    }
    var turn = uprightTurn(e)
    let (ink, cardLevel) = levels(raw, around: e.center, radius: (e.a * e.b).squareRoot())
    var card = try resample(photo, map(turn), width: size, height: size, with: context)
    for _ in 0..<3 {
        turn -= figureTurn(card, pixelsPerMM: pixelsPerMM, threshold: (ink + cardLevel) / 2)
        card = try resample(photo, map(turn), width: size, height: size, with: context)
    }
    let centre = trueCentre(card, pixelsPerMM: pixelsPerMM)
    card = straighten(raw, size: size, affine: map(turn), centre: centre, pixelsPerMM: pixelsPerMM)
    // Then the full plane-to-plane correction from every printed ring.
    let sets = [12.5, 25, 50, 75, 100, 125]
        .map { (radius: $0, points: ringPoints(card, radius: $0, pixelsPerMM: pixelsPerMM, ink: ink, paper: cardLevel)) }
        .filter { $0.points.count > 60 }
    guard !sets.isEmpty else { throw PhotoError("Found none of the printed rings") }
    let fit = fitRefinement(sets)
    card = straighten(raw, size: size, affine: map(turn), centre: centre, pixelsPerMM: pixelsPerMM, refine: fit.refinement)
    let check = trueCentre(card, pixelsPerMM: pixelsPerMM)
    photoLog.debug("Straightened: rings \(fit.rms, format: .fixed(precision: 3)) mm RMS, black's edge \(found.rmsMM, format: .fixed(precision: 3)) mm RMS")
    return Rectified(card: card, ink: ink, cardLevel: cardLevel, pixelsPerMM: pixelsPerMM, residual: check, rms: fit.rms,
                     sourcePixelsPerMM: (e.a * e.b).squareRoot() / Target.blackRadius, edgeRMS: found.rmsMM)
}
