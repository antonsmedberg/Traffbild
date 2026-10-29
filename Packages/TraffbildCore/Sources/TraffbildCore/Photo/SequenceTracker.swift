// Following a card through a recording or the live camera. Each frame is locked onto the
// target plane at a reduced size and compared with the card as last accepted. A change the
// size and shape of a hole that holds for several frames is measured with HoleFit and
// reported as a new shot; light that changes evenly or slowly, and frames where the card is
// lost for a moment, leave no holes. Shots fall into series of five.

import CoreGraphics
import Foundation

/// A shot found in a sequence.
public struct TrackedShot: Sendable, Hashable {
    /// 1 for the first shot found.
    public var number: Int
    /// Where it hit and how sure that is.
    public var fit: HoleFit
    /// When the hole first showed, and when it had held long enough to count, seconds.
    public var appeared: Double
    public var confirmed: Double

    public init(number: Int, fit: HoleFit, appeared: Double, confirmed: Double) {
        self.number = number
        self.fit = fit
        self.appeared = appeared
        self.confirmed = confirmed
    }

    /// Which series of five it belongs to, 0 for the first.
    public var series: Int { series(of: Target.shotsPerSeries) }

    /// Which series it belongs to with `length` shots a series, 0 for the first.
    public func series(of length: Int) -> Int { (number - 1) / length }
    public var shot: Shot { fit.shot }
}

/// What one frame showed.
public struct TrackerFrame: Sendable {
    /// The black disk in the frame, pixels (y down); nil when the card was not found.
    public var disk: PixelEllipse?
    /// Shots confirmed in this frame.
    public var shots: [TrackedShot] = []
    /// So much of the card changed at once, for long enough (a new card, pasters, a sudden
    /// shadow), that the tracker took what it now sees as the card.
    public var restarted = false
    /// The card is found but so small in the frame that a hole would be under
    /// `Settings.smallestHole` pixels across: nothing on it is compared or counted.
    public var tooSmall = false
}

public struct SequenceTracker: Sendable {
    public struct Settings: Sendable {
        /// Frames a change must hold before it counts as a hole.
        public var confirmFrames = 3
        /// How far a pixel's lightness must move, in parts of the ink-to-paper contrast, to
        /// count as changed, at least: under the photo finder's quarter, since a frame is
        /// smaller and softer than a photo; a noisy frame raises it (see `process`). Tuned on
        /// the data helper's sequences, where 0.2 missed .22 holes and 0.12 added false ones.
        public var threshold: Float = 0.15
        /// Frames without the card before its lock is found afresh.
        public var lostFrames = 8
        /// The card's extent round its centre, mm, and the rectified card's resolution limits.
        public var frameMM = 280.0
        public var resolution = 2.0...4.0
        /// The resolution a confirmed hole is measured at.
        public var measuringPixelsPerMM = 8.0
        /// The smallest hole looked for, pixels across in the frame. On the data helper's
        /// recordings the tracker found 6 of 52 smaller holes and 64 false ones: what changes
        /// at that size is mostly noise and compression.
        public var smallestHole = 4.0
        public init() {}
    }

    struct Candidate: Sendable {
        var centre: Point
        var appeared: Double
        var hits: Int
        var seen: Bool
        /// Measured once already and no opening showed: it is measured again at twice the frames.
        var tried = false

        func ready(_ frames: Int) -> Bool { hits >= (tried ? 2 * frames : frames) }
    }

    public let caliber: Double
    public let settings: Settings
    public private(set) var shots: [TrackedShot] = []
    /// The card's lock in the last frame it was found in.
    public private(set) var lock: CardLock?
    /// Where to look for the black disk in the first frame, if the caller knows (a tap).
    private var hint: PhotoHint?
    private var pixelsPerMM = 0.0
    private var reference: [Float] = []
    private var watched: [Bool] = []
    private var pending: [Candidate] = []
    private var missing = 0
    private var unsettled = 0
    /// Frames locked so far.
    private var locks = 0
    /// Frames averaged into the accepted card so far, and how many it starts from.
    private var settled = 0
    static let settlingFrames = 4

    public init(caliber: Double, settings: Settings = Settings(), hint: PhotoHint? = nil) {
        self.caliber = caliber
        self.settings = settings
        self.hint = hint
    }

    /// The shots in series of five, in the order they were found.
    public var series: [[TrackedShot]] {
        stride(from: 0, to: shots.count, by: Target.shotsPerSeries).map { Array(shots[$0..<min($0 + Target.shotsPerSeries, shots.count)]) }
    }

    /// Takes the next frame, taken at `time` seconds.
    public mutating func process(_ frame: Bitmap, at time: Double) -> TrackerFrame {
        guard let found = locked(frame) else { return lost() }
        missing = 0
        let (lock, card) = found
        self.lock = lock
        guard lock.sourcePixelsPerMM * caliber >= settings.smallestHole else { return TrackerFrame(disk: lock.ellipse, tooSmall: true) }
        let size = card.width
        let seen = (0..<(size * size)).map { Float(card.luma($0 % size, $0 / size)) }
        // The accepted card starts as the mean of the first frames, so its own noise is small.
        guard reference.count == seen.count, settled >= Self.settlingFrames else {
            if reference.count != seen.count {
                reference = seen
                watched = watchedPixels(size: size)
                settled = 1
            } else {
                settled += 1
                for i in reference.indices { reference[i] += (seen[i] - reference[i]) / Float(settled) }
            }
            return TrackerFrame(disk: lock.ellipse)
        }
        // Lined up with the accepted card first: a camera held by hand slips a pixel or two.
        let current = aligned(seen, to: reference, size: size, use: watched)
        // Change against the accepted card, in parts of the ink-to-paper contrast. Light that
        // falls differently (a cloud's shadow, the exposure, the vignette) scales what the card
        // shows, the paper more than the ink: each pixel is first scaled back by how much a
        // 24 mm box round it brightened or darkened (16 added for the dark, so the ink's noise
        // is not blown up).
        let contrast = Float(max(1, lock.paper - lock.ink))
        let radius = Int((12 * pixelsPerMM).rounded())
        let now = boxMean(current, size: size, radius: radius), then = boxMean(reference, size: size, radius: radius)
        // The frame as it would look in the accepted card's light: what the accepted card
        // takes in, so it keeps one light and never gains patches of another.
        let relit = current.indices.map { current[$0] * (then[$0] + 16) / (now[$0] + 16) }
        let raw = relit.indices.map { (relit[$0] - reference[$0]) / contrast }
        // A hole is millimetres across, the frame's noise a pixel: smoothed over about half a
        // millimetre, and the threshold kept at 3.5 times what is left of the noise.
        let change = boxMean(raw, size: size, radius: max(1, Int((0.5 * pixelsPerMM).rounded())))
        // Through a scope whose field hides the black's edge (the lock is the rings'), the frame
        // outside the field is darker than anything printed on the card. Nothing within 8 mm of
        // that dark (in the frame or in the accepted card) is compared: the field's edge sliding
        // over the card is no change. A hole's dark opening is too small to count.
        var outside = [Bool](repeating: false, count: change.count)
        if lock.byRings {
            let darkness = Float(lock.ink) / 4
            outside = boxMean(current.indices.map { min(current[$0], reference[$0]) < darkness ? 1 : 0 }, size: size, radius: Int((10 * pixelsPerMM).rounded()))
                .map { $0 >= 0.1 }
        }
        let sample = stride(from: 0, to: change.count, by: 7).filter { watched[$0] && !outside[$0] }.map { abs(change[$0]) }.sorted()
        let noise = sample.isEmpty ? 0 : 1.4826 * sample[sample.count / 2]
        let threshold = max(settings.threshold, 3.5 * noise)
        // Where the print has an edge, a slip of a fraction of a pixel looks like change: the
        // threshold rises with the accepted card's slope there.
        let slope = gradient(reference, size: size).map { $0 / contrast }
        var marked = [Bool](repeating: false, count: change.count)
        var area = 0
        for i in change.indices where watched[i] && !outside[i] && abs(change[i]) > threshold + 1.2 * slope[i] {
            marked[i] = true
            area += 1
        }
        let areaMM = Double(area) / (pixelsPerMM * pixelsPerMM)
        let single = Double.pi * caliber * caliber / 4
        // Far more change than a few holes make: a new card, pasters or a sudden shadow.
        if areaMM > max(1500, 12 * single) {
            unsettled += 1
            guard unsettled >= settings.confirmFrames else { return TrackerFrame(disk: lock.ellipse) }
            reference = current
            settled = 1
            pending = []
            unsettled = 0
            return TrackerFrame(disk: lock.ellipse, restarted: true)
        }
        unsettled = 0
        follow(holes(in: marked, size: size), at: time)

        var result = TrackerFrame(disk: lock.ellipse)
        let ready = pending.filter { $0.ready(settings.confirmFrames) }
        pending.removeAll { $0.ready(settings.confirmFrames) }
        if !ready.isEmpty {
            // From frame to frame the lock is carried over a camera's moves, close enough to see
            // change but not always to place a hole: before measuring it is found afresh, and
            // kept if its rings fit better than the carried one's, whose turn is levelled again.
            let hint = PhotoHint(centre: lock.ellipse.center, radius: (lock.ellipse.a * lock.ellipse.b).squareRoot())
            var carried = lock
            carried.turn -= figureTurn(card, pixelsPerMM: pixelsPerMM, threshold: (lock.ink + lock.paper) / 2)
            let fresh = try? lockCard(in: frame, hint: hint, previous: nil, pixelsPerMM: pixelsPerMM, frameMM: settings.frameMM).lock
            let lock = fresh.map { $0.rms <= carried.rms ? $0 : carried } ?? carried
            self.lock = lock
            let rings = PrintedRings(Rectified(card: card, ink: lock.ink, cardLevel: lock.paper, pixelsPerMM: pixelsPerMM, residual: (0, 0), rms: lock.rms,
                                               sourcePixelsPerMM: lock.sourcePixelsPerMM, edgeRMS: lock.edgeRMS))
            for candidate in ready {
                // A change on a hole already counted: a paster, or torn paper moving. A new hole
                // can overlap an old one, so only one this close is taken for it.
                if shots.contains(where: { hypot($0.fit.fitted.x - candidate.centre.x, $0.fit.fitted.y - candidate.centre.y) < 0.3 * caliber }) {
                    accept(relit, around: candidate.centre, size: size)
                    continue
                }
                let masking = shots.map(\.fit.fitted)
                let fit: HoleFit
                // A window round the change straightened finely through the same lock, for the opening's edge.
                let measurement = FrameMeasurement(frame, lock: lock, rings: rings, around: candidate.centre, pixelsPerMM: settings.measuringPixelsPerMM,
                                                   caliber: caliber)
                if let edge = measurement.edgeFit(near: candidate.centre, masking: masking) {
                    fit = edge
                } else if candidate.tried {
                    // No opening shows (a small hole far off, or light): the change's middle and an
                    // honest spread, once it has held twice as long as a hole that shows.
                    fit = measurement.unseen(candidate.centre)
                } else {
                    var waiting = candidate
                    waiting.tried = true
                    pending.append(waiting)
                    continue
                }
                let shot = TrackedShot(number: shots.count + 1, fit: fit, appeared: candidate.appeared, confirmed: time)
                shots.append(shot)
                result.shots.append(shot)
                accept(relit, around: fit.fitted, size: size)
            }
        }
        // Where nothing is happening the accepted card takes in what slowly changes on the card.
        for i in reference.indices where !marked[i] && abs(change[i]) < 0.5 * threshold {
            reference[i] += 0.1 * (relit[i] - reference[i])
        }
        return result
    }

    /// The card in this frame on the target plane, or nil when it can't be found.
    private mutating func locked(_ frame: Bitmap) -> (lock: CardLock, card: Bitmap)? {
        // The last lock, a tap, the finder, the printed rings (through a scope the black can
        // fill the eyepiece's field and show no edge) or, as through a scope aimed at the
        // target, the middle of the frame taken for a tap in the black.
        let start = lock.map { PhotoHint(centre: $0.ellipse.center, radius: ($0.ellipse.a * $0.ellipse.b).squareRoot()) } ?? hint ?? findBlackDisk(in: frame)
            ?? (try? ringDisk(in: frame, near: nil)).map { PhotoHint(centre: $0.ellipse.center, radius: ($0.ellipse.a * $0.ellipse.b).squareRoot()) }
            ?? TraffbildCore.hint(around: CGPoint(x: Double(frame.width) / 2, y: Double(frame.height) / 2), in: frame)
        guard let start else { return nil }
        if pixelsPerMM == 0 {
            // Twice the frame's own resolution, within limits: finer only costs time.
            let source = start.radius / Target.blackRadius
            pixelsPerMM = min(settings.resolution.upperBound, max(settings.resolution.lowerBound, (2 * source).rounded()))
        }
        // Each frame is lined up with the accepted card anyway; the turn, which places the holes,
        // is levelled again on the figures every eighth frame and before a hole is measured.
        locks += 1
        return try? lockCard(in: frame, hint: start, previous: lock, pixelsPerMM: pixelsPerMM, frameMM: settings.frameMM, relevel: locks % 8 == 0)
    }

    /// A frame without the card: candidates wait, and after a while the lock is found afresh.
    private mutating func lost() -> TrackerFrame {
        missing += 1
        if missing >= settings.lostFrames { lock = nil }
        return TrackerFrame(disk: nil)
    }

    /// Changes that are the size and shape of a hole (mm, y up), a patch the size of several
    /// split by k-means as the photo finder splits them.
    private func holes(in marked: [Bool], size: Int) -> [Point] {
        let single = Double.pi * caliber * caliber / 4
        let c = Double(size) / 2
        var found: [Point] = []
        // On the black a hole changes as a ring of torn fibre round an opening that barely
        // changes, often in pieces: pieces closer than 0.4 calibre are one hole.
        for members in groups(marked, width: size, pixelsPerMM: pixelsPerMM, joinMM: max(1, 0.4 * caliber)) {
            let area = Double(members.count) / (pixelsPerMM * pixelsPerMM)
            // A hole that overlaps one already counted changes only its new part: a tenth of a hole is enough.
            guard area >= max(1.5, 0.1 * single), area <= 8 * single else { continue }
            let points = members.map { Point(x: (Double($0 % size) + 0.5 - c) / pixelsPerMM, y: -(Double($0 / size) + 0.5 - c) / pixelsPerMM) }
            let xs = points.map(\.x), ys = points.map(\.y)
            let extent = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
            // Round, as a hole and its ring of fibre are, not a line the lock slid over: the
            // spread along its long axis at most 4 times that across it (a hole that cuts a
            // printed line changes the line too).
            let (mx, my) = (xs.reduce(0, +) / Double(xs.count), ys.reduce(0, +) / Double(ys.count))
            let (sxx, syy, sxy) = points.reduce((0.0, 0.0, 0.0)) { ($0.0 + ($1.x - mx) * ($1.x - mx), $0.1 + ($1.y - my) * ($1.y - my), $0.2 + ($1.x - mx) * ($1.y - my)) }
            let root = ((sxx - syy) * (sxx - syy) + 4 * sxy * sxy).squareRoot()
            let elongation = ((sxx + syy + root) / max(1e-9, sxx + syy - root)).squareRoot()
            guard extent <= 3 * caliber + 6, elongation <= 4 else { continue }
            let count = min(3, max(1, Int((area / (1.4 * single)).rounded())))
            found += clusterCentres(points, count: count)
        }
        return found
    }

    /// Matches this frame's changes to the waiting candidates: one seen again counts up, one
    /// not seen counts down and goes at zero, and a new one starts at one.
    private mutating func follow(_ changes: [Point], at time: Double) {
        for index in pending.indices { pending[index].seen = false }
        let reach = max(2, 0.5 * caliber)
        for point in changes {
            if let index = pending.indices.filter({ !pending[$0].seen && hypot(pending[$0].centre.x - point.x, pending[$0].centre.y - point.y) < reach })
                .min(by: { hypot(pending[$0].centre.x - point.x, pending[$0].centre.y - point.y) < hypot(pending[$1].centre.x - point.x, pending[$1].centre.y - point.y) }) {
                pending[index].centre = point
                pending[index].hits += 1
                pending[index].seen = true
            } else {
                pending.append(Candidate(centre: point, appeared: time, hits: 1, seen: true))
            }
        }
        for index in pending.indices where !pending[index].seen { pending[index].hits -= 1 }
        pending.removeAll { $0.hits <= 0 }
    }

    /// Takes the current frame as the accepted card round a hole that was counted: its
    /// opening, the torn fibre and the scuffs round it.
    private mutating func accept(_ current: [Float], around centre: Point, size: Int) {
        let c = Double(size) / 2
        let reach = (caliber / 2 + 4) * pixelsPerMM
        let (cx, cy) = (c + centre.x * pixelsPerMM, c - centre.y * pixelsPerMM)
        for y in max(0, Int(cy - reach))...min(size - 1, Int(cy + reach)) {
            for x in max(0, Int(cx - reach))...min(size - 1, Int(cx + reach)) where hypot(Double(x) + 0.5 - cx, Double(y) + 0.5 - cy) <= reach {
                reference[y * size + x] = current[y * size + x]
            }
        }
    }

    /// Where a hole is looked for: on the card to 130 mm out, not on the black's edge (where a
    /// slip of the lock shows most) and not on the printed figures. Their box is wider than the
    /// photo finder's 7.5 mm: a frame is softer than a photo, and a figure's blurred edge that
    /// slips or catches a cloud's shadow looks like a hole. On the data helper's recordings 9 mm
    /// took out 38 of 85 false holes for 8 of 246 holes found.
    private func watchedPixels(size: Int) -> [Bool] {
        let c = Double(size) / 2
        return (0..<(size * size)).map { i in
            let dx = Double(i % size) + 0.5 - c, dy = Double(i / size) + 0.5 - c
            let r = hypot(dx, dy) / pixelsPerMM
            return r <= 130 && abs(r - Target.blackRadius) > 1 && !onFigure(radius: r, angle: atan2(dy, dx), half: 9)
        }
    }
}

/// The mean over a square of side 2 `radius` + 1 round each pixel, from a summed-area table.
func boxMean(_ values: [Float], size: Int, radius: Int) -> [Float] {
    var table = [Double](repeating: 0, count: (size + 1) * (size + 1))
    for y in 0..<size {
        var row = 0.0
        for x in 0..<size {
            row += Double(values[y * size + x])
            table[(y + 1) * (size + 1) + x + 1] = table[y * (size + 1) + x + 1] + row
        }
    }
    var out = [Float](repeating: 0, count: values.count)
    for y in 0..<size {
        let (y0, y1) = (max(0, y - radius), min(size, y + radius + 1))
        for x in 0..<size {
            let (x0, x1) = (max(0, x - radius), min(size, x + radius + 1))
            let sum = table[y1 * (size + 1) + x1] - table[y0 * (size + 1) + x1] - table[y1 * (size + 1) + x0] + table[y0 * (size + 1) + x0]
            out[y * size + x] = Float(sum / Double((y1 - y0) * (x1 - x0)))
        }
    }
    return out
}

/// How steep the lightness is at each pixel, per pixel: the larger of the two central
/// differences either way.
func gradient(_ values: [Float], size: Int) -> [Float] {
    var out = [Float](repeating: 0, count: values.count)
    for y in 1..<(size - 1) {
        for x in 1..<(size - 1) {
            let i = y * size + x
            out[i] = max(abs(values[i + 1] - values[i - 1]), abs(values[i + size] - values[i - size])) / 2
        }
    }
    return out
}
