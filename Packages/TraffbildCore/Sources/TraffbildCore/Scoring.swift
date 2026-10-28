// Scoring on the 25 m precision pistol target (ISSF), ported from web/core.js.
//
// Units are millimetres from the target centre, x right, y up. Angles are degrees
// clockwise from 12 o'clock, the way a shooter reads a clock face.

import Foundation

/// A point on the target in millimetres from the centre, x right, y up.
public struct Point: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Point(x: 0, y: 0)

    /// Distance from the target centre.
    public var radius: Double { hypot(x, y) }
}

/// A hole: its centre and how well that centre is known (one standard deviation, mm; 0 when exact).
public struct Shot: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var sd: Double

    public init(x: Double, y: Double, sd: Double = 0) {
        self.x = x
        self.y = y
        self.sd = sd
    }

    public init(_ point: Point, sd: Double = 0) {
        self.init(x: point.x, y: point.y, sd: sd)
    }

    public var point: Point { Point(x: x, y: y) }
}

/// The printed target's geometry.
public enum Target {
    /// Ring diameters grow by 50 mm per ring.
    public static let ringStep = 25.0
    /// Radius of the inner ten (X).
    public static let innerTen = 12.5
    /// The black aiming area covers rings 7-10.
    public static let blackRadius = 100.0
    /// SPSF precision: 5 shots in 5 minutes.
    public static let shotsPerSeries = 5
    /// Width of the card-coloured lines printed in the black, mm.
    public static let whiteLine = 0.25
    /// Width of the ink lines printed on the card, mm.
    public static let inkLine = 0.35
    /// Height of the printed figures (Arial), mm.
    public static let figureHeight = 9.7
}

/// Radius of a ring's scoring edge, the outside of its line: 10 is 25 mm, 1 is 250 mm.
public func ringRadius(_ value: Int) -> Double {
    Double(11 - value) * Target.ringStep
}

/// The diameter a hole is scored with: ISSF scores 25 m centre-fire with a 9.65 mm
/// measuring edge whatever the calibre (2023 Annex, Paper Target Scoring, 1.4.1), and
/// .22 with 5.6 mm. Holes are still drawn at the bullet's own diameter.
public func gauge(for caliber: Double) -> Double {
    caliber > 6 ? 9.65 : 5.6
}

public struct ShotScore: Sendable, Hashable {
    public var value: Int
    public var innerTen: Bool
}

/// ISSF scoring: a hole that touches a ring's scoring edge gets that ring's value.
public func scoreShot(_ shot: Point, caliber: Double) -> ShotScore {
    let edge = hypot(shot.x, shot.y) - gauge(for: caliber) / 2
    let value = (1...10).reversed().first { edge <= ringRadius($0) } ?? 0
    return ShotScore(value: value, innerTen: edge <= Target.innerTen)
}

/// Direction of a point seen from the centre, 0-360 degrees clockwise from 12 o'clock.
public func clockAngle(_ point: Point) -> Double {
    (atan2(point.x, point.y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
}

/// Clock position to the nearest half hour: 135 degrees is "4:30".
public func clockLabel(_ angle: Double) -> String {
    let halfHours = Int(jsRound(angle / 15)) % 24
    let hour = halfHours / 2 == 0 ? 12 : halfHours / 2
    return "\(hour):\(halfHours % 2 == 1 ? "30" : "00")"
}

/// A clock position read the Swedish way: "4.30", whole hours as "12".
public func clockReading(_ angle: Double) -> String {
    clockLabel(angle).replacingOccurrences(of: ":00", with: "").replacingOccurrences(of: ":30", with: ".30")
}

/// JavaScript's Math.round: halves go up, toward positive infinity.
func jsRound(_ value: Double) -> Double {
    (value + 0.5).rounded(.down)
}

/// The calibres a profile or a photo can be: the bullet's own diameter draws the hole,
/// the ISSF gauge scores it.
public enum Caliber: String, CaseIterable, Codable, Sendable, Identifiable {
    case twentyTwo = "22"
    case thirtyTwo = "32"
    case thirtyEight = "38"
    case nineMillimetre = "9mm"

    public var id: String { rawValue }

    /// Bullet diameter, mm.
    public var diameter: Double {
        switch self {
        case .twentyTwo: 5.6
        case .thirtyTwo: 7.9
        case .thirtyEight: 9.1
        case .nineMillimetre: 9.0
        }
    }

    /// The scoring gauge's diameter, mm.
    public var gauge: Double { TraffbildCore.gauge(for: diameter) }

    public var name: String {
        switch self {
        case .twentyTwo: ".22"
        case .thirtyTwo: ".32"
        case .thirtyEight: ".38"
        case .nineMillimetre: "9 mm"
        }
    }

    /// Rimfire and centre-fire are never pooled into one figure.
    public var isCentreFire: Bool { diameter > 6 }

    /// The calibre a stored diameter belongs to.
    public init(diameter: Double) {
        self = Self.allCases.min { abs($0.diameter - diameter) < abs($1.diameter - diameter) } ?? .twentyTwo
    }
}
