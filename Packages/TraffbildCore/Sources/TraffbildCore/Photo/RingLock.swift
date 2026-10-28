// Placing the card by its printed rings, for frames where the black's edge can't be fitted:
// through a spotting scope the black can fill the eyepiece's field. Inside the black the
// rings at 12.5, 25, 50 and 75 mm are thin light lines round one centre. On a small copy of
// the frame each thin bright line votes for that centre along its normal, and how the lines
// spread out from the centre gives the scale. Then each ring is found along rays at full
// size and one affine is fitted to all of them: a scope's long lens shows the card without
// perspective to speak of.

import CoreGraphics
import Foundation

/// The rings printed light in the black, radii in mm.
let blackRings = [12.5, 25.0, 50.0, 75.0]

/// Rays each ring is looked for along.
let ringRays = 360

/// The black disk (100 mm) where the printed rings put it: how far the ring points lie off
/// the fit (mm RMS), and the levels of the black and of the paper-coloured print in it.
struct RingDisk {
    var ellipse: PixelEllipse
    var rmsMM: Double
    var ink: Double
    var paper: Double
}

/// The black disk as the rings place it: refined from `hint` (the last lock's disk) while
/// the rings are where it says, otherwise found afresh in the whole frame.
func ringDisk(in frame: Bitmap, near hint: PhotoHint?) throws -> RingDisk {
    if let hint, let found = fitRings(frame, from: PixelEllipse(center: hint.centre, a: hint.radius, b: hint.radius, angle: 0)) {
        return found
    }
    guard let start = searchRings(frame), let found = fitRings(frame, from: start) else { throw PhotoError("Found none of the printed rings") }
    return found
}

/// The rings found along rays round `guess` (the black disk) and one affine fitted to all of
/// them: first the two inner rings, looked for 3 mm either side (a start found afresh can
/// be a couple of millimetres out), then all four, 1.5 mm either side, three times over.
/// Nil unless the rings show along a quarter of their rays (both inner ones, then three of
/// the four) and their points lie within a quarter of a millimetre of the fit.
func fitRings(_ frame: Bitmap, from guess: PixelEllipse) -> RingDisk? {
    var disk = guess
    // Below two pixels a millimetre the printed lines are thinner than a pixel.
    guard (disk.a * disk.b).squareRoot() / Target.blackRadius >= 2, let (ink, paper) = ringLevels(frame, disk: disk), paper - ink > 40 else { return nil }
    var rms = Double.infinity
    for (rings, half, needed) in [([12.5, 25.0], 3.0, 2)] + Array(repeating: (blackRings, 1.5, 3), count: 3) {
        let points = ringLinePoints(frame, disk: disk, rings: rings, halfWidthMM: half, contrast: 0.12 * (paper - ink))
        let seen = rings.filter { ring in Double(points.count(where: { $0.ring == ring })) >= 0.25 * Double(ringRays) }
        guard seen.count >= needed, let fit = concentricFit(points, from: disk) else { return nil }
        (disk, rms) = fit
    }
    guard rms < 0.25 else { return nil }
    return RingDisk(ellipse: disk, rmsMM: rms, ink: ink, paper: paper)
}

/// The black's level (the median between the rings near the middle, which is always in the
/// eyepiece's field) and the paper's (the brightest print: the figures).
func ringLevels(_ frame: Bitmap, disk: PixelEllipse) -> (ink: Double, paper: Double)? {
    var ink: [Double] = [], all: [Double] = []
    for k in 0..<360 {
        let t = Double(k) * .pi / 180
        let reach = disk.radius(toward: t) / Target.blackRadius
        func luma(_ r: Double) -> Double? { frame.luma(at: CGPoint(x: disk.center.x + r * reach * cos(t), y: disk.center.y + r * reach * sin(t))) }
        all += stride(from: 1.0, through: 80, by: 0.5).compactMap(luma)
        ink += [6.25, 18.75, 37.5].compactMap(luma)
    }
    guard ink.count > 100, all.count > 1000 else { return nil }
    return (ink.sorted()[ink.count / 2], all.sorted()[all.count * 995 / 1000])
}

/// Along rays from the disk's centre, each of `rings`' lines where it is expected to within
/// `halfWidthMM`: the brightest point, brighter than both ends of the search by `contrast`,
/// to a fraction of a pixel.
func ringLinePoints(_ frame: Bitmap, disk: PixelEllipse, rings: [Double], halfWidthMM: Double, contrast: Double) -> [(point: CGPoint, ring: Double)] {
    let scale = (disk.a * disk.b).squareRoot() / Target.blackRadius
    let half = halfWidthMM * scale, step = 0.5
    let count = Int((2 * half / step).rounded()) + 1
    var samples = [Double](repeating: 0, count: count)
    var out: [(point: CGPoint, ring: Double)] = []
    for k in 0..<ringRays {
        let t = Double(k) / Double(ringRays) * 2 * .pi
        let (ux, uy) = (cos(t), sin(t))
        let reach = disk.radius(toward: t) / Target.blackRadius
        rays: for ring in rings {
            let start = ring * reach - half
            for i in 0..<count {
                let r = start + Double(i) * step
                guard let l = frame.luma(at: CGPoint(x: disk.center.x + r * ux, y: disk.center.y + r * uy)) else { continue rays }
                samples[i] = l
            }
            guard let peak = samples.indices.dropFirst().dropLast().max(by: { samples[$0] < samples[$1] }) else { continue }
            let quarter = count / 4
            let before = samples[..<quarter].sorted()[quarter / 2], after = samples[(count - quarter)...].sorted()[quarter / 2]
            guard samples[peak] - max(before, after) > contrast else { continue }
            // The vertex of the parabola through the peak and its neighbours.
            let (a, b, c) = (samples[peak - 1], samples[peak], samples[peak + 1])
            let shift = a - 2 * b + c < 0 ? 0.5 * (a - c) / (a - 2 * b + c) : 0
            let r = start + (Double(peak) + shift) * step
            out.append((CGPoint(x: disk.center.x + r * ux, y: disk.center.y + r * uy), ring))
        }
    }
    return out
}

/// One affine for all the rings: the centre and the symmetric matrix M with
/// (p - c)ᵀ M (p - c) = R² on the ring of radius R, by Gauss-Newton on each point's
/// radius in mm, from `start`. Points further off than three times the median (holes,
/// figures) are dropped as it goes. The black disk it gives, and the RMS in mm.
func concentricFit(_ points: [(point: CGPoint, ring: Double)], from start: PixelEllipse) -> (ellipse: PixelEllipse, rms: Double)? {
    // Millimetres round the start's centre: M is then near the identity.
    let s = (start.a * start.b).squareRoot() / Target.blackRadius
    let o = start.center
    let (ca, sa) = (cos(start.angle), sin(start.angle))
    let (ia, ib) = (pow(s * Target.blackRadius / start.a, 2), pow(s * Target.blackRadius / start.b, 2))
    var p = [0, 0, ca * ca * ia + sa * sa * ib, ca * sa * (ia - ib), sa * sa * ia + ca * ca * ib]  // cx, cy, m11, m12, m22
    var active = points.map { (x: ($0.point.x - o.x) / s, y: ($0.point.y - o.y) / s, ring: $0.ring) }
    func residual(_ q: (x: Double, y: Double, ring: Double)) -> (value: Double, gradient: [Double])? {
        let (dx, dy) = (q.x - p[0], q.y - p[1])
        let (mx, my) = (p[2] * dx + p[3] * dy, p[3] * dx + p[4] * dy)
        let squared = dx * mx + dy * my
        guard squared > 0 else { return nil }
        let rho = squared.squareRoot()
        return (rho - q.ring, [-mx / rho, -my / rho, dx * dx / (2 * rho), dx * dy / rho, dy * dy / (2 * rho)])
    }
    for iteration in 0..<6 {
        var system = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 5)
        for q in active {
            guard let (value, g) = residual(q) else { continue }
            for i in 0..<5 {
                for j in 0..<5 { system[i][j] += g[i] * g[j] }
                system[i][5] -= g[i] * value
            }
        }
        guard let step = solve(system) else { return nil }
        for i in 0..<5 { p[i] += step[i] }
        if iteration == 1 || iteration == 3 {
            let off = active.map { residual($0).map { abs($0.value) } ?? .infinity }
            let limit = max(0.1, 3 * off.sorted()[off.count / 2])
            active = zip(active, off).filter { $0.1 <= limit }.map(\.0)
            guard active.count > 100 else { return nil }
        }
    }
    let off = active.compactMap { residual($0)?.value }
    let rms = (off.reduce(0) { $0 + $1 * $1 } / Double(max(1, off.count))).squareRoot()
    // M's eigenvalues: the smaller lies along the long axis.
    let (m11, m12, m22) = (p[2], p[3], p[4])
    let mean = (m11 + m22) / 2, spread = (((m11 - m22) / 2) * ((m11 - m22) / 2) + m12 * m12).squareRoot()
    guard mean - spread > 0 else { return nil }
    let ellipse = PixelEllipse(center: CGPoint(x: o.x + s * p[0], y: o.y + s * p[1]), a: Target.blackRadius * s / (mean - spread).squareRoot(),
                               b: Target.blackRadius * s / (mean + spread).squareRoot(), angle: 0.5 * atan2(2 * m12, m11 - m22) + .pi / 2)
    return (ellipse, rms)
}

/// Finds the rings without help, on a copy of the frame about 640 pixels across: the thin
/// bright lines (a strong fall of the lightness across them, little along, the line brighter
/// than both sides), each voting along its normal for the centre; then the scale at which
/// the most of the four rings show round that centre, from 2 to 12 pixels a millimetre.
func searchRings(_ frame: Bitmap) -> PixelEllipse? {
    let f = max(1, (max(frame.width, frame.height) + 639) / 640)
    let (w, h) = (frame.width / f, frame.height / f)
    guard w > 40, h > 40 else { return nil }
    var small = [Float](repeating: 0, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            var sum = 0.0
            for v in 0..<f { for u in 0..<f { sum += frame.luma(x * f + u, y * f + v) } }
            small[y * w + x] = Float(sum / Double(f * f))
        }
    }
    // Smoothed four times by 1-2-1 each way (a blur of about 1.4 pixels), so the curvature
    // across a line comes out the same at any angle.
    for _ in 0..<4 {
        var across = small
        for y in 0..<h { for x in 1..<(w - 1) { across[y * w + x] = (small[y * w + x - 1] + 2 * small[y * w + x] + small[y * w + x + 1]) / 4 } }
        for y in 1..<(h - 1) { for x in 0..<w { small[y * w + x] = (across[(y - 1) * w + x] + 2 * across[y * w + x] + across[(y + 1) * w + x]) / 4 } }
    }
    let sorted = stride(from: 0, to: small.count, by: 3).map { small[$0] }.sorted()
    let contrast = max(4, 0.1 * (sorted[sorted.count * 99 / 100] - sorted[sorted.count / 2]))
    func at(_ x: Double, _ y: Double) -> Float {
        small[min(h - 1, max(0, Int(y.rounded()))) * w + min(w - 1, max(0, Int(x.rounded())))]
    }
    var lines: [(x: Double, y: Double, nx: Double, ny: Double)] = []
    for y in 3..<(h - 3) {
        for x in 3..<(w - 3) {
            let i = y * w + x
            let sxx = small[i + 1] - 2 * small[i] + small[i - 1], syy = small[i + w] - 2 * small[i] + small[i - w]
            let sxy = (small[i + w + 1] - small[i - w + 1] - small[i + w - 1] + small[i - w - 1]) / 4
            let root = (((sxx - syy) / 2) * ((sxx - syy) / 2) + sxy * sxy).squareRoot()
            let low = (sxx + syy) / 2 - root, high = (sxx + syy) / 2 + root
            guard low < -contrast / 4, high > 0.3 * low else { continue }
            let angle = 0.5 * atan2(Double(sxy), Double(sxx - syy)) + .pi / 2
            let (nx, ny) = (cos(angle), sin(angle))
            let here = small[i]
            guard here >= at(Double(x) + nx, Double(y) + ny), here >= at(Double(x) - nx, Double(y) - ny),
                  here - at(Double(x) + 2.5 * nx, Double(y) + 2.5 * ny) > contrast / 2, here - at(Double(x) - 2.5 * nx, Double(y) - 2.5 * ny) > contrast / 2
            else { continue }
            lines.append((Double(x), Double(y), nx, ny))
        }
    }
    guard lines.count > 200 else { return nil }
    var votes = [Float](repeating: 0, count: w * h)
    let reach = Double(max(w, h)) / 2
    for line in lines {
        for sign in [-1.0, 1.0] {
            var t = 3.0
            while t < reach {
                let (x, y) = (Int((line.x + sign * t * line.nx).rounded()), Int((line.y + sign * t * line.ny).rounded()))
                guard x >= 0, y >= 0, x < w, y < h else { break }
                votes[y * w + x] += 1
                t += 1
            }
        }
    }
    var best = (score: Float(0), x: 0, y: 0)
    for y in 2..<(h - 2) {
        for x in 2..<(w - 2) {
            var score: Float = 0
            for v in -2...2 { for u in -2...2 { score += votes[(y + v) * w + x + u] } }
            if score > best.score { best = (score, x, y) }
        }
    }
    // The point the lines' normals pass closest to, from the vote's peak: least squares,
    // keeping only the lines that pass within a shrinking reach (a ring's lines all pass
    // through it, a figure's and a hole's do not).
    var (cx, cy) = (Double(best.x), Double(best.y))
    for limit in [12.0, 6, 3, 1.5] {
        var (a, b, c, d, e) = (0.0, 0.0, 0.0, 0.0, 0.0)
        for line in lines {
            let (tx, ty) = (-line.ny, line.nx)
            guard abs((cx - line.x) * tx + (cy - line.y) * ty) < limit else { continue }
            let along = line.x * tx + line.y * ty
            (a, b, c) = (a + tx * tx, b + tx * ty, c + ty * ty)
            (d, e) = (d + tx * along, e + ty * along)
        }
        let det = a * c - b * b
        guard det > 1e-6 else { return nil }
        (cx, cy) = ((c * d - b * e) / det, (a * e - b * d) / det)
    }
    let centre = CGPoint(x: cx * Double(f) + Double(f - 1) / 2, y: cy * Double(f) + Double(f - 1) / 2)
    // Which two-degree directions show a line at each radius (in steps of the small copy's pixel).
    let bins = Int(reach) + 2
    var seen = [[Bool]](repeating: [Bool](repeating: false, count: 180), count: bins)
    for line in lines {
        let (dx, dy) = (line.x - cx, line.y - cy)
        let r = Int(hypot(dx, dy).rounded())
        guard r < bins else { continue }
        seen[r][min(179, Int((atan2(dy, dx) + .pi) / (2 * .pi) * 180))] = true
    }
    func shown(_ radius: Double) -> Double {
        let r = Int(radius.rounded())
        guard r >= 2, r + 2 < bins else { return 0 }
        return Double((0..<180).count(where: { a in (-2...2).contains { seen[r + $0][a] } })) / 180
    }
    var scale = (score: 0.0, pixelsPerMM: 0.0)
    var k = 2.0
    while k <= 12 {
        let score = blackRings.reduce(0) { $0 + shown($1 * k / Double(f)) }
        if score > scale.score { scale = (score, k) }
        k *= 1.003
    }
    guard scale.score >= 1 else { return nil }
    let radius = Target.blackRadius * scale.pixelsPerMM
    return PixelEllipse(center: centre, a: radius, b: radius, angle: 0)
}
