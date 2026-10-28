// Locking the card in a video frame: the black disk's ellipse, the turn levelled on the
// printed figures, the first-order perspective and the plane-to-plane correction from the
// printed rings, as `rectify` finds them for a photo, but at a reduced size, without Core
// Image, and kept from frame to frame while the camera holds still.

import CoreGraphics
import Foundation

/// How a frame maps onto the target plane.
public struct CardLock: Sendable {
    /// The black disk in the frame, pixels, y down.
    public var ellipse: PixelEllipse
    var turn: Double
    var centre: (dx: Double, dy: Double)
    var refinement: Refinement
    /// Median luma of the black and of the card just outside it, in this frame.
    var ink: Double
    var paper: Double
    /// How far ring points sit off their fitted circles, mm RMS: the correction's own error.
    var rms: Double
    /// How far the black's edge lies off its ellipse in the frame, mm RMS.
    var edgeRMS: Double
    /// Placed by the printed rings: the black's edge did not show, as when a scope's
    /// eyepiece hides it.
    var byRings = false

    /// The frame's pixels per mm at the black's edge.
    var sourcePixelsPerMM: Double { (ellipse.a * ellipse.b).squareRoot() / Target.blackRadius }

    /// Where a target point (mm, x right, y up) lies in the frame: pixels from its top-left
    /// corner, y down, the first pixel's centre at (0.5, 0.5). For drawing the lock over the
    /// picture, and for checking it against a known mapping.
    public func framePoint(of point: Point) -> CGPoint {
        // The way `straighten` goes: the ring correction, then the first-order perspective,
        // then the disk's affine frame back to the photo's pixels (whose centres it counts
        // from 0), at any scale.
        let a = refinement.inverse((point.x, -point.y))
        let d = 1 + (centre.dx * a.x + centre.dy * a.y) / 1e4
        let scale = 10.0, size = 0
        let frame = CGPoint(x: (a.x + centre.dx) / d * scale - 0.5, y: (a.y + centre.dy) / d * scale - 0.5)
        let photo = frame.applying(diskFrame(ellipse, turn: turn, pixelsPerMM: scale, size: size).inverted())
        return CGPoint(x: photo.x + 0.5, y: photo.y + 0.5)
    }

    /// `other` with its axis named the way this lock's is. An ellipse's angle is only defined
    /// up to a half turn, and the turn that levels the card assumes one; a disk seen nearly
    /// straight on has no axis to speak of, and its fitted angle is noise, so it keeps this one.
    func aligned(_ other: PixelEllipse) -> PixelEllipse {
        var aligned = other
        aligned.angle = other.a / other.b < 1.02 ? ellipse.angle : ellipse.angle + remainder(other.angle - ellipse.angle, .pi)
        return aligned
    }

    /// The turn that keeps the card as this lock has it once the disk is fitted as `other`.
    /// The turn counts from the ellipse's axis, and a disk that is nearly round has its axis
    /// named at random: what carries over is how far the camera is rolled from the photo's up.
    func turn(for other: PixelEllipse) -> Double {
        turn - uprightTurn(ellipse) + uprightTurn(other)
    }

    /// Whether `other` shows the disk where this lock has it, within `pixels` and three
    /// parts in a thousand of its size: the camera held still, so the rest of the lock holds.
    func steady(_ other: PixelEllipse, pixels: Double = 0.75) -> Bool {
        hypot(other.center.x - ellipse.center.x, other.center.y - ellipse.center.y) < pixels
            && abs(other.a / ellipse.a - 1) < 0.003 && abs(other.b / ellipse.b - 1) < 0.003
    }
}

/// The card in `frame` mapped onto the target plane at `pixelsPerMM`, `frameMM` across,
/// centred on the target. The disk is fitted again in every frame; after a small move the
/// `previous` lock's turn, perspective and ring correction carry over (the turn is levelled
/// again on the figures when `relevel` asks), and otherwise everything is found afresh.
/// Where the black's edge can't be fitted, the printed rings place the card (`ringLock`).
func lockCard(in frame: Bitmap, hint: PhotoHint, previous: CardLock?, pixelsPerMM: Double, frameMM: Double, relevel: Bool = true) throws -> (lock: CardLock, card: Bitmap) {
    func fromRings() throws -> (lock: CardLock, card: Bitmap) {
        try ringLock(in: frame, hint: hint, previous: previous, pixelsPerMM: pixelsPerMM, frameMM: frameMM, relevel: relevel)
    }
    // A good fit lies within a fifth of a millimetre or half a pixel of its edge on every kind
    // of frame; one further off has fitted something else (a disk cut by a scope's field).
    guard let found = try? blackEllipse(in: frame, hint: hint),
          found.rmsMM < 0.5 || found.rmsMM * (found.ellipse.a * found.ellipse.b).squareRoot() / Target.blackRadius < 0.75
    else { return try fromRings() }
    let e = previous?.aligned(found.ellipse) ?? found.ellipse
    let size = Int((frameMM * pixelsPerMM).rounded())
    let radius = (e.a * e.b).squareRoot()
    let (ink, paper) = levels(frame, around: e.center, radius: radius)
    // Paper and black too alike just outside the edge: as through an eyepiece, whose field
    // ends there.
    guard paper - ink > 40 else { return try fromRings() }
    func straightened(_ turn: Double, _ centre: (dx: Double, dy: Double), _ refine: Refinement) -> Bitmap {
        straighten(frame, size: size, affine: diskFrame(e, turn: turn, pixelsPerMM: pixelsPerMM, size: size), centre: centre,
                   pixelsPerMM: pixelsPerMM, refine: refine)
    }
    if let previous, previous.steady(e) {
        var lock = previous
        (lock.ellipse, lock.turn, lock.ink, lock.paper, lock.edgeRMS, lock.byRings) = (e, previous.turn(for: e), ink, paper, found.rmsMM, false)
        return (lock, straightened(lock.turn, lock.centre, lock.refinement))
    }
    if let previous, hypot(e.center.x - previous.ellipse.center.x, e.center.y - previous.ellipse.center.y) < 0.3 * radius,
       abs(radius / (previous.ellipse.a * previous.ellipse.b).squareRoot() - 1) < 0.05 {
        // A small move: the perspective holds, and the turn is levelled again from where it was.
        var lock = previous
        (lock.ellipse, lock.turn, lock.ink, lock.paper, lock.edgeRMS, lock.byRings) = (e, previous.turn(for: e), ink, paper, found.rmsMM, false)
        let card = straightened(lock.turn, lock.centre, lock.refinement)
        guard relevel else { return (lock, card) }
        lock.turn -= figureTurn(card, pixelsPerMM: pixelsPerMM, threshold: (ink + paper) / 2)
        return (lock, straightened(lock.turn, lock.centre, lock.refinement))
    }
    var turn = uprightTurn(e)
    var card = straightened(turn, (0, 0), .identity)
    for _ in 0..<3 {
        turn -= figureTurn(card, pixelsPerMM: pixelsPerMM, threshold: (ink + paper) / 2)
        card = straightened(turn, (0, 0), .identity)
    }
    let centre = trueCentre(card, pixelsPerMM: pixelsPerMM)
    card = straightened(turn, centre, .identity)
    let sets = [12.5, 25, 50, 75, 100, 125]
        .map { (radius: $0, points: ringPoints(card, radius: $0, pixelsPerMM: pixelsPerMM, ink: ink, paper: paper)) }
        .filter { $0.points.count > 60 }
    guard !sets.isEmpty else { throw PhotoError("Found none of the printed rings") }
    let fit = fitRefinement(sets)
    let lock = CardLock(ellipse: e, turn: turn, centre: centre, refinement: fit.refinement, ink: ink, paper: paper, rms: fit.rms, edgeRMS: found.rmsMM)
    return (lock, straightened(turn, centre, fit.refinement))
}

/// The card in `frame` placed by its printed rings (RingLock.swift), for a frame whose
/// black's edge can't be fitted: the affine the rings give, no perspective, and the turn
/// carried as the camera's roll from `previous` (the photo's up for the first lock),
/// levelled on the figures as `lockCard` levels it.
func ringLock(in frame: Bitmap, hint: PhotoHint, previous: CardLock?, pixelsPerMM: Double, frameMM: Double, relevel: Bool) throws -> (lock: CardLock, card: Bitmap) {
    let rings = try ringDisk(in: frame, near: hint)
    let e = previous?.aligned(rings.ellipse) ?? rings.ellipse
    let size = Int((frameMM * pixelsPerMM).rounded())
    func straightened(_ turn: Double) -> Bitmap {
        straighten(frame, size: size, affine: diskFrame(e, turn: turn, pixelsPerMM: pixelsPerMM, size: size), centre: (0, 0), pixelsPerMM: pixelsPerMM)
    }
    let radius = (e.a * e.b).squareRoot()
    let small = previous.map {
        hypot(e.center.x - $0.ellipse.center.x, e.center.y - $0.ellipse.center.y) < 0.3 * radius && abs(radius / ($0.ellipse.a * $0.ellipse.b).squareRoot() - 1) < 0.05
    } ?? false
    var turn = previous?.turn(for: e) ?? uprightTurn(e)
    var card = straightened(turn)
    for _ in 0..<(small ? (relevel ? 1 : 0) : 3) {
        turn -= figureTurn(card, pixelsPerMM: pixelsPerMM, threshold: (rings.ink + rings.paper) / 2)
        card = straightened(turn)
    }
    let lock = CardLock(ellipse: e, turn: turn, centre: (0, 0), refinement: .identity, ink: rings.ink, paper: rings.paper, rms: rings.rmsMM, edgeRMS: rings.rmsMM,
                        byRings: true)
    return (lock, card)
}
