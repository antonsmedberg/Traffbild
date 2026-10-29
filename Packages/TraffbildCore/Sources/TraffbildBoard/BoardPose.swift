// The card's pose in front of the board's camera, and how a point in the view maps onto
// the card and back. The camera never moves: it sits `distance` in front of the card's
// centre looking down -z, so the raking light stays where it is while the card turns. The
// card is not quite flat: points map onto its slightly waved face.

import CoreGraphics
import simd
import TraffbildCore

/// Where the card sits in front of the board's camera. It turns about its own centre and
/// slides across the view; zoom narrows the camera's field of view, so a zoomed card keeps
/// the gentle perspective of a card held at arm's length.
public struct BoardPose: Sendable, Hashable {
    /// Turned about the card's horizontal axis, radians; positive brings its top toward you.
    public var pitch = 0.0
    /// Turned about its vertical axis, radians; positive brings its left edge toward you.
    public var yaw = 0.0
    /// Twisted in its own plane, radians; positive turns it anticlockwise as you see it.
    public var roll = 0.0
    /// 1 frames the whole card.
    public var zoom = 1.0
    /// How far the card is slid across the view, metres (x right, y up).
    public var pan = SIMD2<Double>.zero

    public init(pitch: Double = 0, yaw: Double = 0, roll: Double = 0, zoom: Double = 1, pan: SIMD2<Double> = .zero) {
        self.pitch = pitch
        self.yaw = yaw
        self.roll = roll
        self.zoom = zoom
        self.pan = pan
    }

    public static let straight = BoardPose()
    /// The most the card tilts either way: 40 degrees.
    public static let maxTilt = 40 * Double.pi / 180
    /// The most it twists either way: 20 degrees.
    public static let maxTwist = 20 * Double.pi / 180
    public static let zoomRange = 1.0...8.0
    /// The furthest the card slides either way: until its edge reaches the middle of the view,
    /// so every part of it can be looked at close up; metres.
    public static let reach = SIMD2(BoardPrint.cardWidth, BoardPrint.cardHeight) / 2000
    /// The camera's distance from the card, metres.
    public static let distance = 0.7
    /// The card and a margin round it, half its height and half its width, metres.
    static let framed = SIMD2(BoardPrint.cardWidth, BoardPrint.cardHeight) / 2000 * 1.05

    /// Within a quarter of a degree, a hundredth of the zoom and a millimetre of straight.
    public var isStraight: Bool {
        abs(pitch) < 0.004 && abs(yaw) < 0.004 && abs(roll) < 0.004 && abs(zoom - 1) < 0.01 && simd_length(pan) < 0.001
    }

    /// Within the tilt, twist, zoom and slide limits.
    public func clamped() -> BoardPose {
        var pose = self
        pose.pitch = min(Self.maxTilt, max(-Self.maxTilt, pitch))
        pose.yaw = min(Self.maxTilt, max(-Self.maxTilt, yaw))
        pose.roll = min(Self.maxTwist, max(-Self.maxTwist, roll))
        pose.zoom = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, zoom))
        pose.pan = simd_clamp(pan, -Self.reach, Self.reach)
        return pose
    }

    /// The vertical field of view, radians, that frames the whole card with a margin in a
    /// view `aspect` times as wide as it is tall, narrowed by the zoom.
    public func fieldOfView(aspect: Double) -> Double {
        let half = max(Self.framed.y, Self.framed.x / aspect)
        return 2 * atan(half / Self.distance / zoom)
    }

    /// The card's placement in the scene: twisted in its plane and turned about its centre,
    /// then slid.
    public var transform: simd_double4x4 {
        let slide = simd_double4x4(translation: SIMD3(pan.x, pan.y, 0))
        let turn = simd_double4x4(simd_quatd(angle: yaw, axis: [0, 1, 0]) * simd_quatd(angle: pitch, axis: [1, 0, 0])
                                      * simd_quatd(angle: roll, axis: [0, 0, 1]))
        return slide * turn
    }

    /// The point on the card, mm from the target centre (y up), under `location` in a view of
    /// `size` (points, y down); nil where the ray runs along the card or the card is behind it.
    /// The ray meets the card's plane, then, step by step, its waved face: each step moves
    /// the point by the wave's slope times the last move, so four make it exact.
    public func cardPoint(at location: CGPoint, in size: CGSize) -> Point? {
        guard size.width > 0, size.height > 0 else { return nil }
        let aspect = size.width / size.height
        let t = tan(fieldOfView(aspect: aspect) / 2)
        let direction = SIMD3(t * aspect * (2 * location.x / size.width - 1), t * (1 - 2 * location.y / size.height), -1)
        let inverse = transform.inverse
        let origin = inverse * SIMD4(0, 0, Self.distance, 1)
        let along = inverse * SIMD4(direction, 0)
        guard abs(along.z) > 1e-12 else { return nil }
        var s = -origin.z / along.z
        for _ in 0..<4 {
            let height = CardSurface.height(at: Point(x: (origin.x + s * along.x) * 1000, y: (origin.y + s * along.y) * 1000)) / 1000
            s = (height - origin.z) / along.z
        }
        guard s > 0 else { return nil }
        return Point(x: (origin.x + s * along.x) * 1000, y: (origin.y + s * along.y) * 1000)
    }

    /// Where a point on the card (mm, y up) shows in a view of `size`; nil behind the camera.
    public func viewPoint(of point: Point, in size: CGSize) -> CGPoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        let aspect = size.width / size.height
        let t = tan(fieldOfView(aspect: aspect) / 2)
        let world = transform * SIMD4(point.x / 1000, point.y / 1000, CardSurface.height(at: point) / 1000, 1)
        let depth = Self.distance - world.z
        guard depth > 1e-9 else { return nil }
        let x = world.x / depth / (t * aspect)
        let y = world.y / depth / t
        return CGPoint(x: (x + 1) / 2 * size.width, y: (1 - y) / 2 * size.height)
    }

    /// Zoomed by `factor` about `location`: the card point under it stays under it. Not held
    /// within `zoomRange`: the fingers' rubber band and the pose the card rests at do that.
    public func zoomed(by factor: Double, about location: CGPoint, in size: CGSize) -> BoardPose {
        var pose = self
        pose.zoom = zoom * factor
        guard let anchor = cardPoint(at: location, in: size) else { return pose }
        let held = transform * SIMD4(anchor.x / 1000, anchor.y / 1000, CardSurface.height(at: anchor) / 1000, 1)
        let aspect = size.width / size.height
        let t = tan(pose.fieldOfView(aspect: aspect) / 2)
        let depth = Self.distance - held.z
        let wanted = SIMD2(t * aspect * (2 * location.x / size.width - 1), t * (1 - 2 * location.y / size.height)) * depth
        pose.pan += wanted - SIMD2(held.x, held.y)
        return pose
    }

    /// Slid by a finger's move of `translation` points, so the card follows the fingers.
    public func panned(by translation: CGSize, in size: CGSize) -> BoardPose {
        var pose = self
        let metresPerPoint = 2 * tan(fieldOfView(aspect: size.width / size.height) / 2) * Self.distance / size.height
        pose.pan += SIMD2(translation.width, -translation.height) * metresPerPoint
        return pose
    }
}

/// The card's slight wave: a card pinned to the board bows a little, its corners lifted about
/// a millimetre toward you and a soft ripple across it.
public enum CardSurface {
    /// How far the card's face stands in front of its plane at `point` (mm, y up), in mm:
    /// from -0.3 to 1.2 over a card, about a degree at its steepest.
    public static func height(at point: Point) -> Double {
        let (u, v) = (point.x / 130, point.y / 130)
        return 0.75 * (u * u + 0.8 * v * v) + 0.3 * sin(2.3 * u + 0.6) * cos(1.8 * v - 0.4) - 0.35
    }
}

extension simd_double4x4 {
    init(translation t: SIMD3<Double>) {
        self = matrix_identity_double4x4
        columns.3 = SIMD4(t, 1)
    }
}
