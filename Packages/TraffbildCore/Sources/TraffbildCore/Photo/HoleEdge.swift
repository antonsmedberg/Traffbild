// Measuring a hole by its opening's edge, for frames of a recording: the bullet cuts a
// round opening, and round it the card tears, scuffs and takes the lead's wipe, mostly to
// one side. A disc fitted to what changed is drawn toward that side; the opening's edge is
// round and centred on the bullet. Checked on the data helper's labelled sequences.

import CoreGraphics
import Foundation

/// A frame of a recording read for the hole that just appeared in it: a window round the
/// change straightened finely through the frame's lock, and the printed rings from the whole
/// card at the tracking resolution, for the correction.
struct FrameMeasurement: Sendable {
    /// The window, its middle (mm, y up) and its resolution.
    let window: Bitmap
    let middle: Point
    let pixelsPerMM: Double
    /// Bullet diameter, mm.
    let caliber: Double
    let lock: CardLock
    let rings: PrintedRings

    /// The window's half-width, mm: room for the opening a calibre and a half from the change.
    static let reach = 20.0

    /// `frame` straightened through `lock` at `pixelsPerMM` round `middle`; `rings` read from
    /// the whole card at the tracking resolution.
    init(_ frame: Bitmap, lock: CardLock, rings: PrintedRings, around middle: Point, pixelsPerMM: Double, caliber: Double) {
        let size = Int((2 * Self.reach * pixelsPerMM).rounded())
        window = straighten(frame, size: size, affine: diskFrame(lock.ellipse, turn: lock.turn, pixelsPerMM: pixelsPerMM, size: size), centre: lock.centre,
                            pixelsPerMM: pixelsPerMM, refine: lock.refinement, offset: (middle.x, -middle.y))
        self.middle = middle
        self.pixelsPerMM = pixelsPerMM
        self.caliber = caliber
        self.lock = lock
        self.rings = rings
    }

    /// A hole's centre corrected through the printed rings beside it (mm, y down).
    func corrected(_ p: (x: Double, y: Double)) -> (x: Double, y: Double, correction: Double) {
        rings.corrected(p, holeRadius: caliber / 2)
    }

    /// The hole whose opening lies near `start` (mm, y up), where a change was seen: the
    /// opening's edge found from the start and from eight points a third of a calibre round
    /// it (a change can lie to one side of its hole), the circle the most rays agree on.
    func edgeFit(near start: Point, masking: [Point] = []) -> HoleFit? {
        let step = caliber / 3
        let starts = [start] + (0..<8).map { Point(x: start.x + step * cos(Double($0) * .pi / 4), y: start.y + step * sin(Double($0) * .pi / 4)) }
        // A circle round a hole already counted is that hole's opening, not this one's; of the
        // rest, the one most rays found, a little less for each calibre it lies from the change.
        func merit(_ fit: HoleFit) -> Double { fit.score - 0.5 * hypot(fit.fitted.x - start.x, fit.fitted.y - start.y) / caliber }
        return starts.compactMap { edgeFit(from: $0, masking: masking, limit: start) }
            .filter { fit in !masking.contains { hypot($0.x - fit.fitted.x, $0.y - fit.fitted.y) < 0.5 * caliber } }
            .max { merit($0) < merit($1) }
    }

    /// The hole whose opening lies round `start` (mm, y up): along 48 rays, where the dark
    /// inside gives way to what is round it (torn fibre and scuffs on the black; the paper or
    /// the lead's wipe on the card), the points fitted to a circle, twice trimmed, and the
    /// rays cast again from its centre. Points inside the holes at `masking` belong to them
    /// and are left out. Nil when too few rays find an edge, the circle is not this calibre's
    /// opening, or it lies too far from `limit`.
    func edgeFit(from start: Point, masking: [Point] = [], limit: Point) -> HoleFit? {
        let ppm = pixelsPerMM, c = Double(window.width) / 2
        let contrast = max(1, lock.paper - lock.ink)
        func lightness(_ p: Point) -> Double? {
            window.luma(at: CGPoint(x: c + (p.x - middle.x) * ppm - 0.5, y: c - (p.y - middle.y) * ppm - 0.5)).map { ($0 - lock.ink) / contrast }
        }
        let radius = caliber / 2
        let rays = 48
        let steps = Array(stride(from: 0.0, through: 1.8 * radius, by: 0.1))
        var centre = start
        var found: (centre: Point, spread: Double, points: Int, coverage: Double)?
        for _ in 0..<3 {
            let directions = (0..<rays).map { Double($0) / Double(rays) * 2 * .pi }
            let profiles = directions.map { angle in steps.map { lightness(Point(x: centre.x + $0 * cos(angle), y: centre.y + $0 * sin(angle))) } }
            // How light the inside is: the median over the middle of the opening.
            let inside = profiles.flatMap { zip(steps, $0).filter { $0.0 <= 0.4 * radius }.compactMap(\.1) }.sorted()
            guard !inside.isEmpty else { return nil }
            let floor = inside[inside.count / 2]
            var points: [CGPoint] = []
            var reached = Set<Int>()
            for (k, profile) in profiles.enumerated() {
                let outside = zip(steps, profile).filter { $0.0 >= 0.5 * radius }.compactMap(\.1)
                guard let peak = outside.max(), peak - floor > 0.12 else { continue }
                let level = floor + 0.5 * (peak - floor)
                for i in 1..<steps.count where steps[i] >= 0.3 * radius {
                    guard let before = profile[i - 1], let here = profile[i], steps[i] <= 1.6 * radius else { break }
                    guard before < level, here >= level else { continue }
                    let r = steps[i - 1] + 0.1 * (level - before) / (here - before)
                    let point = Point(x: centre.x + r * cos(directions[k]), y: centre.y + r * sin(directions[k]))
                    if !masking.contains(where: { hypot($0.x - point.x, $0.y - point.y) < radius }) {
                        points.append(CGPoint(x: point.x, y: point.y))
                        reached.insert(k)
                    }
                    break
                }
            }
            guard points.count >= 12 else { return nil }
            var fit = circle(through: points)
            for _ in 0..<2 {
                let residuals = points.map { abs(hypot($0.x - fit.center.x, $0.y - fit.center.y) - fit.radius) }
                let median = residuals.sorted()[residuals.count / 2]
                points = zip(points, residuals).filter { $0.1 <= max(0.3, 2.5 * median) }.map(\.0)
                guard points.count >= 10 else { return nil }
                fit = circle(through: points)
            }
            guard (0.55 * radius...1.5 * radius).contains(fit.radius),
                  hypot(fit.center.x - limit.x, fit.center.y - limit.y) < max(2.5, 0.8 * caliber)
            else { return nil }
            centre = Point(x: fit.center.x, y: fit.center.y)
            let spread = (points.reduce(0) { $0 + pow(hypot($1.x - fit.center.x, $1.y - fit.center.y) - fit.radius, 2) } / Double(points.count)).squareRoot()
            found = (centre, spread, points.count, Double(reached.count) / Double(rays))
        }
        guard let found else { return nil }
        let fixed = corrected((found.centre.x, -found.centre.y))
        let touching = masking.contains { hypot($0.x - found.centre.x, $0.y - found.centre.y) < caliber }
        // Terms: the circle's own fit (wider when the edge was found only part of the way
        // round), half a pixel of the frame, the ring correction's residual and the local
        // correction, 0.15 mm for torn paper, and 0.3 mm more where it runs into another hole.
        let fitTerm = found.spread * (2 / Double(found.points)).squareRoot() / max(0.3, found.coverage)
        let sd = (fitTerm * fitTerm + pow(0.5 / lock.sourcePixelsPerMM, 2) + pow(lock.rms, 2) + pow(0.05 + 0.15 * abs(fixed.correction), 2) + 0.0225
            + (touching ? 0.09 : 0)).squareRoot()
        return HoleFit(x: round2(fixed.x), y: round2(-fixed.y), sd: round2(sd), fitted: Point(x: round2(found.centre.x), y: round2(found.centre.y)),
                       correction: round2(fixed.correction), method: .fit, score: found.coverage)
    }

    /// A hole whose opening can't be made out: where the change was, corrected through the
    /// rings, with a third of the calibre as its sd (on the labelled sequences such holes sit
    /// one to three millimetres from where they changed the card).
    func unseen(_ point: Point) -> HoleFit {
        let fixed = corrected((point.x, -point.y))
        return HoleFit(x: round2(fixed.x), y: round2(-fixed.y), sd: round2(max(PhotoMeasurement.manualSD, caliber / 3)), fitted: point, correction: round2(fixed.correction),
                       method: .manual, score: 0)
    }
}
