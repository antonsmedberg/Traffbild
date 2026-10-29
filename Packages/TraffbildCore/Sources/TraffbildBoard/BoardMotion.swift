// How the card gives way and springs back. Past each soft limit it gives, ever less, like a
// scroll view pulled past its end; let go, it springs to rest; and the phone's tilt leans it a
// little. Pure maths, tested on the Mac: the app feeds it touches and gravity.

import CoreGraphics
import Foundation
import simd

/// UIScrollView's rubber band: inside `range` a value is itself; past an end it gives way, ever
/// less, and never gets `reach` beyond it. Right at the end it moves at 0.55 of the finger, so
/// the give is felt at once.
public func rubberBanded(_ x: Double, in range: ClosedRange<Double>, reach: Double) -> Double {
    if x > range.upperBound { return range.upperBound + give(x - range.upperBound, reach: reach) }
    if x < range.lowerBound { return range.lowerBound - give(range.lowerBound - x, reach: reach) }
    return x
}

/// The value `rubberBanded` turns into `y`: where the fingers pick up a card still given way.
public func unbanded(_ y: Double, in range: ClosedRange<Double>, reach: Double) -> Double {
    if y > range.upperBound { return range.upperBound + take(y - range.upperBound, reach: reach) }
    if y < range.lowerBound { return range.lowerBound - take(range.lowerBound - y, reach: reach) }
    return y
}

private let bandStiffness = 0.55

private func give(_ over: Double, reach: Double) -> Double {
    reach * (1 - 1 / (1 + bandStiffness * over / reach))
}

private func take(_ given: Double, reach: Double) -> Double {
    reach / bandStiffness * (1 / (1 - min(given / reach, 0.999)) - 1)
}

/// The card in the fingers: what they asked for, without limits, and the card shown for it,
/// given way past each soft limit. One finger tilts it; two twist, pinch and slide it.
public struct BoardHandling: Sendable {
    /// How far a finger's move tilts the card: 0.18 degrees a point, so a drag of 140 points
    /// reaches the soft limit.
    public static let tiltPerPoint = 0.18 * Double.pi / 180
    /// The card tilts freely to 25 degrees either way, then gives way, never past 35.
    public static let softTilt = 25 * Double.pi / 180
    public static let tiltGive = 10 * Double.pi / 180
    /// It twists freely to 15 degrees either way, never past 20.
    public static let softTwist = 15 * Double.pi / 180
    public static let twistGive = 5 * Double.pi / 180
    /// The zoom gives way past 1 and 8 by at most a quarter: from 0.8 to 10.
    public static let zoomGive = log2(1.25)
    /// The slide gives way at most 20 mm past its reach.
    public static let slideGive = 0.02
    /// The fastest a flick sends the card on as it is let go, radians a second: a few degrees
    /// more swing, never a spin.
    public static let flick = 1.2

    private static var tilts: ClosedRange<Double> { -softTilt...softTilt }
    private static var twists: ClosedRange<Double> { -softTwist...softTwist }
    private static var doublings: ClosedRange<Double> { log2(BoardPose.zoomRange.lowerBound)...log2(BoardPose.zoomRange.upperBound) }

    /// The fingers' pose, without limits: the zoom as doublings.
    private var pitch: Double
    private var yaw: Double
    private var roll: Double
    private var doublings: Double
    private var slide: SIMD2<Double>

    /// Picks up the card as it is shown, given way or not.
    public init(holding shown: BoardPose) {
        pitch = unbanded(shown.pitch, in: Self.tilts, reach: Self.tiltGive)
        yaw = unbanded(shown.yaw, in: Self.tilts, reach: Self.tiltGive)
        roll = unbanded(shown.roll, in: Self.twists, reach: Self.twistGive)
        doublings = unbanded(log2(shown.zoom), in: Self.doublings, reach: Self.zoomGive)
        slide = SIMD2(unbanded(shown.pan.x, in: -BoardPose.reach.x...BoardPose.reach.x, reach: Self.slideGive),
                      unbanded(shown.pan.y, in: -BoardPose.reach.y...BoardPose.reach.y, reach: Self.slideGive))
    }

    /// The card as it is shown: where the fingers hold it, given way past each soft limit.
    public var shown: BoardPose {
        BoardPose(pitch: rubberBanded(pitch, in: Self.tilts, reach: Self.tiltGive),
                  yaw: rubberBanded(yaw, in: Self.tilts, reach: Self.tiltGive),
                  roll: rubberBanded(roll, in: Self.twists, reach: Self.twistGive),
                  zoom: exp2(rubberBanded(doublings, in: Self.doublings, reach: Self.zoomGive)),
                  pan: SIMD2(rubberBanded(slide.x, in: -BoardPose.reach.x...BoardPose.reach.x, reach: Self.slideGive),
                             rubberBanded(slide.y, in: -BoardPose.reach.y...BoardPose.reach.y, reach: Self.slideGive)))
    }

    /// Whether the card is pushed past any of its soft limits.
    public var isGivingWay: Bool {
        !Self.tilts.contains(pitch) || !Self.tilts.contains(yaw) || !Self.twists.contains(roll) || !Self.doublings.contains(doublings)
            || abs(slide.x) > BoardPose.reach.x || abs(slide.y) > BoardPose.reach.y
    }

    /// Where the card comes to rest once let go: straight again, at its zoom and slide brought
    /// within their limits.
    public var rest: BoardPose {
        let shown = shown
        return BoardPose(zoom: shown.zoom, pan: shown.pan).clamped()
    }

    /// Tilted by a finger's move of `translation` points.
    public mutating func tilt(by translation: CGSize) {
        yaw += translation.width * Self.tiltPerPoint
        pitch += translation.height * Self.tiltPerPoint
    }

    /// Twisted by `angle` radians, clockwise as the fingers turn.
    public mutating func twist(by angle: Double) {
        roll -= angle
    }

    /// Slid by the fingers' move of `translation` points in a view of `size`.
    public mutating func slide(by translation: CGSize, in size: CGSize) {
        let shown = shown
        slide += shown.panned(by: translation, in: size).pan - shown.pan
    }

    /// Zoomed by `factor` about `location`: the card point under the fingers stays under them.
    public mutating func zoom(by factor: Double, about location: CGPoint, in size: CGSize) {
        guard factor > 0 else { return }
        let before = shown
        doublings += log2(factor)
        let held = before.zoomed(by: shown.zoom / before.zoom, about: location, in: size)
        slide = SIMD2(unbanded(held.pan.x, in: -BoardPose.reach.x...BoardPose.reach.x, reach: Self.slideGive),
                      unbanded(held.pan.y, in: -BoardPose.reach.y...BoardPose.reach.y, reach: Self.slideGive))
    }

    /// The spring's starting speed as the fingers let go: a finger's flick of `tilt` points a
    /// second and a twist of `twist` radians a second, clockwise, each kept within `flick`.
    public static func velocity(tilt: CGPoint, twist: Double) -> SIMD8<Double> {
        let rates = SIMD8(tilt.y * tiltPerPoint, tilt.x * tiltPerPoint, -twist, 0, 0, 0, 0, 0)
        return simd_clamp(rates, SIMD8(repeating: -flick), SIMD8(repeating: flick))
    }
}

/// How the card springs to rest: a damped spring on each axis.
public struct BoardSpring: Sendable, Equatable {
    /// Seconds for one swing, as SwiftUI's springs count it.
    public var response: Double
    /// 1 comes to rest without passing it; less swings a little past it first.
    public var damping: Double

    public init(response: Double, damping: Double) {
        self.response = response
        self.damping = damping
    }

    public static let standard = BoardSpring(response: 0.45, damping: 0.8)
    /// With Reduce Motion: quicker, and never past where it comes to rest.
    public static let reduced = BoardSpring(response: 0.3, damping: 1)
}

/// The card on its way: where it is, and how fast each axis moves (radians a second for the
/// angles, doublings a second for the zoom, metres a second for the slide).
public struct BoardMotion: Sendable, Equatable {
    public var pose: BoardPose
    public var velocity: SIMD8<Double>

    public init(pose: BoardPose = .straight, velocity: SIMD8<Double> = .zero) {
        self.pose = pose
        self.velocity = velocity
    }

    /// Moves on toward `rest` for `seconds`, in steps of at most 1/240 s so a slow frame never
    /// throws it; once close and slow enough, it is there.
    public mutating func advance(toward rest: BoardPose, by seconds: Double, spring: BoardSpring) {
        let goal = rest.axes
        var x = pose.axes
        var v = velocity
        let omega = 2 * Double.pi / spring.response
        var left = min(max(0, seconds), 0.1)
        while left > 0 {
            let dt = min(left, 1.0 / 240)
            v += (-omega * omega * (x - goal) - 2 * spring.damping * omega * v) * dt
            x += v * dt
            left -= dt
        }
        if (x - goal).max() < 1e-5, -(x - goal).min() < 1e-5, v.max() < 1e-4, -v.min() < 1e-4 {
            x = goal
            v = .zero
        }
        pose = BoardPose(axes: x)
        velocity = v
    }
}

extension BoardPose {
    /// The pose as numbers a spring can move: pitch, yaw, roll, the zoom's doublings and the
    /// slide; the zoom by its logarithm so that each doubling takes as long.
    var axes: SIMD8<Double> { SIMD8(pitch, yaw, roll, log2(zoom), pan.x, pan.y, 0, 0) }

    init(axes: SIMD8<Double>) {
        self.init(pitch: axes[0], yaw: axes[1], roll: axes[2], zoom: exp2(axes[3]), pan: SIMD2(axes[4], axes[5]))
    }
}

/// The card's lean with the phone: a few degrees, following how the phone is tilted against how
/// it was held a moment ago, so that only a movement shows and a phone held still lets the card
/// settle straight.
public struct BoardParallax: Sendable {
    /// Degrees of lean for each degree the phone tilts.
    public static let gain = 0.25
    /// The most it leans either way: 3 degrees.
    public static let limit = 3 * Double.pi / 180
    /// Seconds for the reference to catch up with a phone held still.
    public static let settling = 1.5
    /// Seconds for the lean to follow the phone, or to fade once it is off.
    public static let smoothing = 0.1

    /// The lean (pitch, yaw), radians.
    public private(set) var lean = SIMD2<Double>.zero
    private var reference: SIMD2<Double>?

    public init() {}

    /// One frame: gravity in the phone's axes (g; x right, y up, z out of the screen), or nil
    /// while the lean is off (no motion data, Reduce Motion, a finger on the board).
    public mutating func advance(gravity: SIMD3<Double>?, by seconds: Double) {
        let dt = max(0, seconds)
        var wanted = SIMD2<Double>.zero
        if let gravity, let tilt = Self.tilt(of: gravity) {
            let held = reference ?? tilt
            var change = tilt - held
            change.x = remainder(change.x, 2 * Double.pi)
            wanted = simd_clamp(change * Self.gain, SIMD2(repeating: -Self.limit), SIMD2(repeating: Self.limit))
            reference = held + change * (1 - exp(-dt / Self.settling))
        } else {
            reference = nil
        }
        lean += (wanted - lean) * (1 - exp(-dt / Self.smoothing))
    }

    /// How far the phone is tipped back from upright (0 upright, a quarter turn face up) and
    /// rolled to the side, radians; nil for no clear direction of gravity.
    static func tilt(of gravity: SIMD3<Double>) -> SIMD2<Double>? {
        let length = simd_length(gravity)
        guard length > 0.5 else { return nil }
        let g = gravity / length
        return SIMD2(atan2(-g.z, -g.y), asin(g.x))
    }
}
