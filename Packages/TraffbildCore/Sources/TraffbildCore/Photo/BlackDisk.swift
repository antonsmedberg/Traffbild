// Finding the black aiming disk in a photo: roughly (to start from), then as an ellipse
// fitted to its edge (scripts/photo.swift `blackEllipse`).

import CoreGraphics
import Foundation

/// Where the black disk is roughly, photo pixels (y down).
public struct PhotoHint: Sendable, Hashable, Codable {
    public var centre: CGPoint
    public var radius: Double

    public init(centre: CGPoint, radius: Double) {
        self.centre = centre
        self.radius = radius
    }
}

/// An ellipse in photo pixels, y down.
public struct PixelEllipse: Sendable, Hashable {
    public var center: CGPoint
    /// Semi-major axis, pixels.
    public var a: Double
    /// Semi-minor axis, pixels.
    public var b: Double
    /// Direction of the major axis, radians, y down.
    public var angle: Double

    public init(center: CGPoint, a: Double, b: Double, angle: Double) {
        self.center = center
        self.a = a
        self.b = b
        self.angle = angle
    }

    /// Distance from the centre to the ellipse in direction `t` (radians, y down).
    func radius(toward t: Double) -> Double {
        let u = cos(t - angle), v = sin(t - angle)
        return 1 / (u * u / (a * a) + v * v / (b * b)).squareRoot()
    }

    /// About how far, in pixels, `p` lies off the ellipse.
    func distance(_ p: CGPoint) -> Double {
        let t = atan2(p.y - center.y, p.x - center.x)
        return hypot(p.x - center.x, p.y - center.y) - radius(toward: t)
    }
}

/// Least-squares conic A u² + B uv + C v² + D u + E v = 1 through the points, in
/// coordinates centred on `origin` and scaled by `scale` for a well-conditioned
/// system; nil unless it is an ellipse.
func fitEllipse(_ points: [CGPoint], origin: CGPoint, scale: Double) -> PixelEllipse? {
    var m = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 5)
    for p in points {
        let u = (p.x - origin.x) / scale, v = (p.y - origin.y) / scale
        let row = [u * u, u * v, v * v, u, v]
        for i in 0..<5 {
            for j in 0..<5 { m[i][j] += row[i] * row[j] }
            m[i][5] += row[i]
        }
    }
    guard let s = solve(m) else { return nil }
    let (a, b, c, d, e) = (s[0], s[1], s[2], s[3], s[4])
    let det = 4 * a * c - b * b
    guard det > 0 else { return nil }
    let u0 = (b * e - 2 * c * d) / det, v0 = (b * d - 2 * a * e) / det
    let level = a * u0 * u0 + b * u0 * v0 + c * v0 * v0 + d * u0 + e * v0 - 1  // negative inside
    let root = ((a - c) * (a - c) + b * b).squareRoot()
    let small = (a + c - root) / 2, large = (a + c + root) / 2
    guard small > 0, level < 0 else { return nil }
    return PixelEllipse(center: CGPoint(x: origin.x + u0 * scale, y: origin.y + v0 * scale),
                        a: (-level / small).squareRoot() * scale, b: (-level / large).squareRoot() * scale,
                        angle: 0.5 * atan2(b, a - c) + .pi / 2)
}

/// Median luma of the black (30-60 mm out) and of the white zone just outside it
/// (110-120 mm), sampled round a rough centre and radius.
func levels(_ photo: Bitmap, around center: CGPoint, radius: Double) -> (ink: Double, card: Double) {
    var ink: [Double] = [], card: [Double] = []
    for degree in 0..<360 {
        let t = Double(degree) * .pi / 180
        for f in stride(from: 0.3, through: 0.6, by: 0.05) {
            if let l = photo.luma(at: CGPoint(x: center.x + f * radius * cos(t), y: center.y + f * radius * sin(t))) { ink.append(l) }
        }
        for f in stride(from: 1.1, through: 1.2, by: 0.025) {
            if let l = photo.luma(at: CGPoint(x: center.x + f * radius * cos(t), y: center.y + f * radius * sin(t))) { card.append(l) }
        }
    }
    guard !ink.isEmpty, !card.isEmpty else { return (0, 255) }
    return (ink.sorted()[ink.count / 2], card.sorted()[card.count / 2])
}

/// Where rays from the ellipse's centre cross from the black into the white zone and
/// stay white for 3 mm (so not a hole, a ring line or a figure), to a fraction of a pixel.
func edgePoints(_ photo: Bitmap, near guess: PixelEllipse, threshold: Double) -> [CGPoint] {
    (0..<720).compactMap { step in
        let t = Double(step) * .pi / 360
        let (dx, dy) = (cos(t), sin(t))
        let expected = guess.radius(toward: t)
        func luma(_ r: Double) -> Double? { photo.luma(at: CGPoint(x: guess.center.x + r * dx, y: guess.center.y + r * dy)) }
        var r = 0.75 * expected
        while r < 1.25 * expected {
            guard let here = luma(r) else { return nil }
            if here > threshold,
               stride(from: 0.5, through: 0.03 * expected, by: 0.5).allSatisfy({ (luma(r + $0) ?? 0) > threshold }),
               let before = luma(r - 0.5) {
                let edge = r - 0.5 + 0.5 * min(1, max(0, (threshold - before) / (here - before)))
                return CGPoint(x: guess.center.x + edge * dx, y: guess.center.y + edge * dy)
            }
            r += 0.5
        }
        return nil
    }
}

/// The black disk as an ellipse: rays, fit, drop the rays a hole or glare cut short, fit
/// again. `rmsMM` is how far the edge lies off the ellipse.
func blackEllipse(in photo: Bitmap, hint: PhotoHint) throws -> (ellipse: PixelEllipse, rmsMM: Double, points: Int) {
    let start = hint.centre
    let (ink, card) = levels(photo, around: start, radius: hint.radius)
    var ellipse = PixelEllipse(center: start, a: hint.radius, b: hint.radius, angle: 0)
    var points: [CGPoint] = []
    for _ in 0..<3 {
        points = edgePoints(photo, near: ellipse, threshold: (ink + card) / 2)
        for _ in 0..<3 {
            guard points.count > 200, let fitted = fitEllipse(points, origin: ellipse.center, scale: hint.radius) else {
                throw PhotoError("Could not fit the black disk (\(points.count) edge points)")
            }
            ellipse = fitted
            let residuals = points.map { abs(ellipse.distance($0)) }
            let median = residuals.sorted()[residuals.count / 2]
            points = zip(points, residuals).filter { $0.1 <= max(1.0, 3 * median) }.map(\.0)
        }
    }
    let pixelsPerMM = (ellipse.a * ellipse.b).squareRoot() / Target.blackRadius
    let rms = (points.reduce(0) { $0 + pow(ellipse.distance($1), 2) } / Double(points.count)).squareRoot()
    return (ellipse, rms / pixelsPerMM, points.count)
}

/// Finds the black disk without help: on a small copy of the photo, the dark patch that
/// is round, clear of the photo's edges and ringed by bright card, at a few darkness
/// levels; the best one's box gives the centre and radius.
public func findBlackDisk(in photo: Bitmap) -> PhotoHint? {
    let step = max(1, max(photo.width, photo.height) / 400)
    let w = photo.width / step, h = photo.height / step
    guard w > 20, h > 20 else { return nil }
    var small = [Double](repeating: 0, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            var sum = 0.0
            for dy in 0..<step {
                for dx in 0..<step { sum += photo.luma(x * step + dx, y * step + dy) }
            }
            small[y * w + x] = sum / Double(step * step)
        }
    }
    func at(_ x: Double, _ y: Double) -> Double? {
        let ix = Int(x), iy = Int(y)
        return ix >= 0 && iy >= 0 && ix < w && iy < h ? small[iy * w + ix] : nil
    }
    var best: (score: Double, hint: PhotoHint)?
    for threshold in stride(from: 50.0, through: 130, by: 20) {
        var seen = [Bool](repeating: false, count: w * h)
        for start in 0..<(w * h) where small[start] < threshold && !seen[start] {
            var stack = [start]
            seen[start] = true
            var count = 0, minX = w, maxX = 0, minY = h, maxY = 0, darkness = 0.0
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                count += 1
                darkness += small[i]
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                    let n = ny * w + nx
                    if !seen[n] && small[n] < threshold {
                        seen[n] = true
                        stack.append(n)
                    }
                }
            }
            let boxW = Double(maxX - minX + 1), boxH = Double(maxY - minY + 1)
            guard minX > 0, minY > 0, maxX < w - 1, maxY < h - 1, boxW >= 12, boxH >= 12,
                  boxW / boxH > 0.55, boxH / boxW > 0.55 else { continue }
            // A disk fills pi/4 of its box; ring lines and figures take a little off.
            let fill = Double(count) / (boxW * boxH)
            guard fill > 0.6, fill < 0.85 else { continue }
            let cx = Double(minX + maxX + 1) / 2, cy = Double(minY + maxY + 1) / 2
            let rx = boxW / 2, ry = boxH / 2
            var ring: [Double] = []
            for k in 0..<72 {
                let t = Double(k) * .pi / 36
                for f in [1.15, 1.25, 1.35] {
                    if let l = at(cx + f * rx * cos(t), cy + f * ry * sin(t)) { ring.append(l) }
                }
            }
            guard ring.count > 100 else { continue }
            let card = ring.sorted()[ring.count / 4]
            let ink = darkness / Double(count)
            guard card - ink > 60 else { continue }
            let score = Double(count) * (1 - abs(fill - .pi / 4)) * (card - ink)
            if best == nil || score > best!.score {
                best = (score, PhotoHint(centre: CGPoint(x: cx * Double(step), y: cy * Double(step)), radius: (rx + ry) / 2 * Double(step)))
            }
        }
    }
    return best?.hint
}

/// A hint from a tap in the black: where rays from the tap first reach bright card for
/// good, fitted to a circle without the rays a hole or a figure stopped early.
public func hint(around point: CGPoint, in photo: Bitmap) -> PhotoHint? {
    let longest = Double(max(photo.width, photo.height))
    guard let inside = photo.luma(at: point) else { return nil }
    var edge: [CGPoint] = []
    for k in 0..<72 {
        let t = Double(k) * .pi / 36
        var r = 2.0
        var bright = 0
        while r < longest / 2 {
            guard let l = photo.luma(at: CGPoint(x: point.x + r * cos(t), y: point.y + r * sin(t))) else { break }
            bright = l > inside + 70 ? bright + 1 : 0
            if bright == 4 {
                edge.append(CGPoint(x: point.x + (r - 3) * cos(t), y: point.y + (r - 3) * sin(t)))
                break
            }
            r += 1
        }
    }
    guard edge.count >= 36 else { return nil }
    var fit = circle(through: edge)
    for _ in 0..<2 {
        let residuals = edge.map { abs(hypot($0.x - fit.center.x, $0.y - fit.center.y) - fit.radius) }
        let median = residuals.sorted()[residuals.count / 2]
        edge = zip(edge, residuals).filter { $0.1 <= max(2, 3 * median) }.map(\.0)
        guard edge.count >= 24 else { return nil }
        fit = circle(through: edge)
    }
    guard fit.radius.isFinite, fit.radius > 10 else { return nil }
    return PhotoHint(centre: fit.center, radius: fit.radius)
}
