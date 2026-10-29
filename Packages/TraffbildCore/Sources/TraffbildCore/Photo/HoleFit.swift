// Fitting holes in a straightened photo (scripts/photo.swift `fitHoles`): a disc of the
// bullet's diameter fitted to what each hole changed in the print, touching holes fitted
// in turn with each other masked, each centre corrected through the printed rings beside
// it, and an uncertainty per hole. Plus finding the holes to start from.

import CoreGraphics
import Foundation

/// A measured hole.
public struct HoleFit: Sendable, Hashable {
    public enum Method: String, Sendable, Codable {
        /// A disc fitted to the hole.
        case fit
        /// A position placed by hand (or where the hole sits on a figure or shows too little).
        case manual
    }

    /// mm, y up: after the local ring correction, what to score.
    public var x: Double
    public var y: Double
    /// mm, one standard deviation of the centre.
    public var sd: Double
    /// mm, y up: the disc fit in the straightened photo, before the ring correction.
    public var fitted: Point
    /// mm the printed rings beside the hole moved it.
    public var correction: Double
    public var method: Method
    /// How clearly the disc stands out (mean evidence inside minus round it); 0 for a hand-placed hole.
    public var score: Double

    public init(x: Double, y: Double, sd: Double, fitted: Point, correction: Double, method: Method, score: Double) {
        self.x = x
        self.y = y
        self.sd = sd
        self.fitted = fitted
        self.correction = correction
        self.method = method
        self.score = score
    }

    public var shot: Shot { Shot(x: x, y: y, sd: sd) }
}

/// Scores a disc of radius `r` at whole-pixel moves from one start: mean evidence inside
/// the disc minus the mean in a ring from r + gap to `outer` (pixels), skipping pixels
/// inside the `excluded` discs (other holes). Moving by whole pixels keeps which pixels
/// fall inside, in the ring or outside the same, so that pattern is worked out once, in
/// the order the pixels are summed, and the other holes' mask once for the whole search.
struct DiscScorer {
    let evidence: UnsafeBufferPointer<Double>
    let width: Int
    let base: (x: Int, y: Int)
    let fraction: (x: Double, y: Double)
    private var inside: [(x: Int, y: Int)] = []
    private var ring: [(x: Int, y: Int)] = []
    private let maskOrigin: (x: Int, y: Int)
    private let maskSide: Int
    private var mask: [Bool]

    init(evidence: UnsafeBufferPointer<Double>, width: Int, start: (x: Double, y: Double), r: Double, gap: Double, outer: Double, reach: Int,
         excluded: [(x: Double, y: Double, r: Double)]) {
        self.evidence = evidence
        self.width = width
        base = (Int(start.x.rounded(.down)), Int(start.y.rounded(.down)))
        fraction = (start.x - Double(base.x), start.y - Double(base.y))
        let low = (x: Int((fraction.x - outer).rounded(.down)), y: Int((fraction.y - outer).rounded(.down)))
        let high = (x: Int((fraction.x + outer).rounded(.down)) + 1, y: Int((fraction.y + outer).rounded(.down)) + 1)
        for oy in low.y...high.y {
            let py = Double(oy) + 0.5 - fraction.y
            for ox in low.x...high.x {
                let d = hypot(Double(ox) + 0.5 - fraction.x, py)
                if d > outer || (d > r && d < r + gap) { continue }
                if d <= r { inside.append((ox, oy)) } else { ring.append((ox, oy)) }
            }
        }
        maskOrigin = (base.x + low.x - reach, base.y + low.y - reach)
        maskSide = max(high.x - low.x, high.y - low.y) + 2 * reach + 1
        mask = [Bool](repeating: false, count: maskSide * maskSide)
        for my in 0..<maskSide {
            let py = Double(maskOrigin.y + my) + 0.5
            for mx in 0..<maskSide {
                let px = Double(maskOrigin.x + mx) + 0.5
                for hole in excluded where hypot(px - hole.x, py - hole.y) < hole.r {
                    mask[my * maskSide + mx] = true
                    break
                }
            }
        }
    }

    /// The score with the disc moved (dx, dy) whole pixels from the start, -1 when nothing of it is on the card.
    func score(_ dx: Int, _ dy: Int) -> Double {
        let cx = base.x + dx, cy = base.y + dy
        func sum(_ offsets: [(x: Int, y: Int)]) -> (total: Double, count: Double) {
            var total = 0.0, count = 0.0
            for offset in offsets {
                let x = cx + offset.x, y = cy + offset.y
                guard x >= 0, y >= 0, x < width, y < width else { continue }
                let mx = x - maskOrigin.x, my = y - maskOrigin.y
                if mx >= 0, my >= 0, mx < maskSide, my < maskSide, mask[my * maskSide + mx] { continue }
                total += evidence[y * width + x]
                count += 1
            }
            return (total, count)
        }
        let inner = sum(inside)
        guard inner.count > 0 else { return -1 }
        let outer = sum(ring)
        return inner.total / inner.count - (outer.count > 0 ? outer.total / outer.count : 0)
    }
}

/// The disc position with the best score near `start` (pixels): a coarse grid, a fine
/// grid round its best point, then a quadratic through the 3 x 3 best neighbours.
func fitDisc(_ evidence: UnsafeBufferPointer<Double>, width w: Int, start: (x: Double, y: Double), r: Double, search: Double, pixelsPerMM: Double,
             excluded: [(x: Double, y: Double, r: Double)]) -> (x: Double, y: Double, score: Double) {
    let coarse = Int(max(1, (pixelsPerMM / 4).rounded()))
    let steps = Int(search.rounded(.down))
    let scorer = DiscScorer(evidence: evidence, width: w, start: start, r: r, gap: 0.4 * pixelsPerMM, outer: r + 1.6 * pixelsPerMM,
                            reach: steps + coarse + 2, excluded: excluded)
    var best = (dx: 0, dy: 0, score: scorer.score(0, 0))
    for dy in stride(from: -steps, through: steps, by: coarse) {
        for dx in stride(from: -steps, through: steps, by: coarse) where hypot(Double(dx), Double(dy)) <= search {
            let value = scorer.score(dx, dy)
            if value > best.score { best = (dx, dy, value) }
        }
    }
    let centre = best
    for dy in -coarse...coarse {
        for dx in -coarse...coarse {
            let value = scorer.score(centre.dx + dx, centre.dy + dy)
            if value > best.score { best = (centre.dx + dx, centre.dy + dy, value) }
        }
    }
    // Sub-pixel: the vertex of a parabola through the best point and its neighbours, per axis.
    let (sx, sy) = (scorer.score(best.dx - 1, best.dy), scorer.score(best.dx + 1, best.dy))
    let (sl, sh) = (scorer.score(best.dx, best.dy - 1), scorer.score(best.dx, best.dy + 1))
    let ox = sx - 2 * best.score + sy == 0 ? 0 : 0.5 * (sx - sy) / (sx - 2 * best.score + sy)
    let oy = sl - 2 * best.score + sh == 0 ? 0 : 0.5 * (sl - sh) / (sl - 2 * best.score + sh)
    return (start.x + Double(best.dx) + max(-0.5, min(0.5, ox)), start.y + Double(best.dy) + max(-0.5, min(0.5, oy)), best.score)
}

/// Where every printed ring lies along each ray of a straightened card, for correcting a
/// hole's centre through the rings beside it.
struct PrintedRings: Sendable {
    /// Ring line middles as printed (mm) for each ring the correction reads.
    static let nominal: [(radius: Double, centre: Double)] = [(12.5, 12.375), (25, 24.875), (50, 49.875), (75, 74.875), (100, 100), (125, 124.825)]

    let rays: [[(angle: Double, radius: Double, x: Double, y: Double)]]
    let global: [Double?]

    init(_ rectified: Rectified) {
        rays = Self.nominal.map { ring in
            ringPoints(rectified.card, radius: ring.radius, pixelsPerMM: rectified.pixelsPerMM, ink: rectified.ink, paper: rectified.cardLevel)
                .map { (angle: atan2($0.y, $0.x), radius: hypot($0.x, $0.y), x: $0.x, y: $0.y) }
        }
        // Each ring's position over the whole card, to fall back on where holes have torn it locally.
        global = rays.map { points in
            let sorted = points.map(\.radius).sorted()
            return sorted.count >= 20 ? sorted[sorted.count / 2] : nil
        }
    }

    /// A hole's centre corrected through the printed rings beside it (mm, y down): the
    /// rings' local radii, read clear of the hole (`holeRadius`), map its radius onto the
    /// printed one, piecewise linearly.
    func corrected(_ p: (x: Double, y: Double), holeRadius: Double) -> (x: Double, y: Double, correction: Double) {
        let rh = hypot(p.x, p.y), th = atan2(p.y, p.x)
        guard rh > 1 else { return (p.x, p.y, 0) }
        var pairs: [(measured: Double, nominal: Double)] = [(0, 0)]  // the centre stays the centre
        for (k, ring) in Self.nominal.enumerated() {
            guard let whole = global[k] else { continue }
            var local = whole
            for width in [8.0, 20.0] {
                let near = rays[k].filter { abs(remainder($0.angle - th, 2 * .pi)) < width * .pi / 180 && hypot($0.x - p.x, $0.y - p.y) > holeRadius + 2 }
                if near.count >= 5 {
                    let sorted = near.map(\.radius).sorted()
                    local = sorted[sorted.count / 2]
                    break
                }
            }
            // A local reading far from the ring's overall position comes from torn print.
            pairs.append((abs(local - whole) <= 0.6 ? local : whole, ring.centre))
        }
        guard pairs.count >= 2 else { return (p.x, p.y, 0) }
        pairs.sort { $0.measured < $1.measured }
        let upper = pairs.firstIndex { $0.measured >= rh } ?? pairs.count - 1
        let (a, b) = upper == 0 ? (pairs[0], pairs[1]) : (pairs[upper - 1], pairs[upper])
        let mapped = a.nominal + (rh - a.measured) * (b.measured == a.measured ? 1 : (b.nominal - a.nominal) / (b.measured - a.measured))
        return (p.x * mapped / rh, p.y * mapped / rh, mapped - rh)
    }
}

/// A straightened photo ready for its holes to be measured: the evidence of change per
/// pixel, and the printed rings, for the local correction.
public struct PhotoMeasurement: Sendable {
    /// A disc fit scoring under this found too little: the hole keeps its given position.
    static let weakScore = 0.15
    /// The sd of a hand-placed position, mm.
    public static let manualSD = 0.6

    public let rectified: Rectified
    /// Bullet diameter, mm.
    public let caliber: Double
    /// Per pixel, how far it differs from its ring, 0-1 at half the ink-to-card contrast.
    let evidence: [Double]
    let rings: PrintedRings

    public init(_ rectified: Rectified, caliber: Double) {
        self.rectified = rectified
        self.caliber = caliber
        let contrast = rectified.cardLevel - rectified.ink
        evidence = deviations(rectified.card, pixelsPerMM: rectified.pixelsPerMM, maxRadiusMM: 130, figures: true)
            .map { min(1, abs($0) / (0.5 * contrast)) }
        rings = PrintedRings(rectified)
    }

    private var pixelsPerMM: Double { rectified.pixelsPerMM }
    private var width: Int { rectified.card.width }
    private var centrePixel: Double { Double(width) / 2 }
    private var discRadius: Double { caliber / 2 * pixelsPerMM }

    /// A hole's centre corrected through the printed rings beside it (mm, y down).
    func corrected(_ p: (x: Double, y: Double)) -> (x: Double, y: Double, correction: Double) {
        rings.corrected(p, holeRadius: caliber / 2)
    }

    /// Fits a hole at each start (mm, y up): two rounds, each hole with the others masked
    /// where they were last placed, and with the holes at `masking` (already measured)
    /// masked throughout; then each centre's uncertainty and ring correction.
    public func fit(_ starts: [Point], masking: [Point] = []) -> [HoleFit] {
        let interval = photoSignposter.beginInterval("Fit holes")
        defer { photoSignposter.endInterval("Fit holes", interval) }
        let (w, c, r, ppm) = (width, centrePixel, discRadius, pixelsPerMM)
        let search = min(2.5, 0.5 * caliber) * ppm
        let origins = starts.map { (x: c + $0.x * ppm, y: c - $0.y * ppm) }
        let masked = masking.map { (x: c + $0.x * ppm, y: c - $0.y * ppm, r: r) }
        return evidence.withUnsafeBufferPointer { evidence in
            var placed = origins.map { (x: $0.x, y: $0.y, score: 0.0) }
            for _ in 0..<2 {
                placed = origins.indices.map { i in
                    let others = placed.indices.filter { $0 != i }.map { (x: placed[$0].x, y: placed[$0].y, r: r) } + masked
                    return fitDisc(evidence, width: w, start: origins[i], r: r, search: search, pixelsPerMM: ppm, excluded: others)
                }
            }
            // How much the centre depends on the assumed size of the opening: refit at 85 and 115 %.
            let spread: [Double] = origins.indices.map { i in
                let others = placed.indices.filter { $0 != i }.map { (x: placed[$0].x, y: placed[$0].y, r: r) } + masked
                let moves = [0.85, 1.15].map { k -> Double in
                    let alt = fitDisc(evidence, width: w, start: (placed[i].x, placed[i].y), r: r * k, search: 0.5 * ppm, pixelsPerMM: ppm,
                                      excluded: others)
                    return hypot(alt.x - placed[i].x, alt.y - placed[i].y) / ppm
                }
                return (moves.reduce(0) { $0 + $1 * $1 } / 2).squareRoot()
            }
            return starts.indices.map { i in
                let p = (x: (placed[i].x - c) / ppm, y: (placed[i].y - c) / ppm)
                let radius = hypot(p.x, p.y)
                // A real hole changes its disc clearly; a weak score means the fit found too little.
                let manual = onFigure(radius: radius, angle: atan2(p.y, p.x), half: 6) || placed[i].score < Self.weakScore
                let use = manual ? (x: starts[i].x, y: -starts[i].y) : p
                let fixed = corrected(use)
                // Holes that run into each other leave it less clear which part is which bullet's.
                let touching = placed.indices.contains { $0 != i && hypot(placed[$0].x - placed[i].x, placed[$0].y - placed[i].y) < 2 * r }
                    || masked.contains { hypot($0.x - placed[i].x, $0.y - placed[i].y) < 2 * r }
                // Terms: the fit's sensitivity to the opening's size, half a photo pixel of noise, the
                // ring fit's residual, the local correction, 0.15 mm for torn paper pulling the opening
                // off-centre, and 0.3 mm more where holes run into each other.
                let sd = manual ? Self.manualSD : (spread[i] * spread[i] + pow(0.5 / rectified.sourcePixelsPerMM, 2) + pow(rectified.rms, 2)
                    + pow(0.05 + 0.15 * abs(fixed.correction), 2) + 0.0225 + (touching ? 0.09 : 0)).squareRoot()
                return HoleFit(x: round2(fixed.x), y: round2(-fixed.y), sd: round2(max(0.1, sd)), fitted: Point(x: round2(use.x), y: round2(-use.y)),
                               correction: round2(fixed.correction), method: manual ? .manual : .fit, score: manual ? 0 : placed[i].score)
            }
        }
    }

    /// A hole placed by hand at `point` (mm, y up): kept where it is, corrected through the rings.
    public func manual(_ point: Point) -> HoleFit {
        let fixed = corrected((point.x, -point.y))
        return HoleFit(x: round2(fixed.x), y: round2(-fixed.y), sd: Self.manualSD, fitted: point, correction: round2(fixed.correction),
                       method: .manual, score: 0)
    }
}

func round2(_ value: Double) -> Double {
    (value * 100).rounded() / 100
}
