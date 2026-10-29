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

/// How many millimetres an overview of a session's holes shows either side of the centre:
/// the whole 6 ring and its figures with 5 mm round them, and wider when a hole lies further
/// out, so that every hole shows whole with the same margin.
public func overviewHalf(_ holes: [Point], caliber: Double) -> Double {
    let margin = 5.0
    let farthest = holes.map { max(abs($0.x), abs($0.y)) + caliber / 2 }.max() ?? 0
    return max(ringRadius(6) + margin, farthest + margin)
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

/// The ISSF rule in whole micrometres (docs/MVP.md): with x = d - r_g, the hole's distance past
/// its gauge, a 10 when x <= 0, otherwise max(0, 10 - (x - 1) div 25 000). Integers, so a gauge
/// touching a ring's edge never slips to the ring outside by a rounding in the last digit.
public func scoreValue(micrometresPastGauge x: Int) -> Int {
    x <= 0 ? 10 : max(0, 10 - (x - 1) / 25_000)
}

/// A length in whole micrometres, to the nearest.
public func micrometres(_ millimetres: Double) -> Int {
    Int((millimetres * 1000).rounded())
}

/// How far a hole's gauge reaches past the target centre, whole micrometres: its centre's
/// distance less the gauge's radius (2 800 for .22, 4 825 for centre fire).
public func micrometresPastGauge(_ shot: Point, caliber: Double) -> Int {
    micrometres(hypot(shot.x, shot.y)) - micrometres(gauge(for: caliber) / 2)
}

/// ISSF scoring: a hole that touches a ring's scoring edge gets that ring's value; an inner
/// ten when the gauge reaches no more than 12,5 mm out. In whole micrometres.
public func scoreShot(_ shot: Point, caliber: Double) -> ShotScore {
    let x = micrometresPastGauge(shot, caliber: caliber)
    return ShotScore(value: scoreValue(micrometresPastGauge: x), innerTen: x <= micrometres(Target.innerTen))
}

/// A hole as the score sheet reads it (docs/MVP.md): its value and inner ten, whether to
/// check it with a gauge, and the training decimal.
public struct HoleScore: Sendable, Hashable {
    public var value: Int
    public var innerTen: Bool
    /// The gauge's edge within 150 µm of a ring's edge, or within twice the hole's measured
    /// uncertainty: "Kontrollera med mall".
    public var checkWithGauge: Bool
    /// 11 - (d - r_g)/25 mm, to a tenth and at most 10,9, and 0,0 for a miss: a training
    /// value, not an ISSF score.
    public var decimal: Double

    public init(value: Int, innerTen: Bool, checkWithGauge: Bool, decimal: Double) {
        self.value = value
        self.innerTen = innerTen
        self.checkWithGauge = checkWithGauge
        self.decimal = decimal
    }
}

/// Within this many micrometres of a ring's edge a hole is checked with the gauge.
public let gaugeCheckMicrometres = 150

/// A hole scored in whole micrometres, with its gauge check and its training decimal.
public func scoreHole(_ shot: Shot, caliber: Double) -> HoleScore {
    let x = micrometresPastGauge(shot.point, caliber: caliber)
    let toEdge = (1...10).map { abs(x - $0 * 25_000) }.min() ?? .max
    let check = toEdge <= gaugeCheckMicrometres || toEdge <= micrometres(2 * shot.sd)
    let value = scoreValue(micrometresPastGauge: x)
    let tenths = value == 0 ? 0 : min(109, (275_000 - x) / 2_500)
    return HoleScore(value: value, innerTen: x <= micrometres(Target.innerTen), checkWithGauge: check, decimal: Double(tenths) / 10)
}

/// A value to a tenth, the Swedish way, as a training decimal reads: "9,4", "10,0", "0,0".
public func tenths(_ decimal: Double) -> String {
    decimal.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "sv_SE")))
}

public extension Shot {
    /// This hole scored, with its gauge check and its training decimal.
    func scored(caliber: Double) -> HoleScore {
        scoreHole(self, caliber: caliber)
    }
}

/// How close a hole sits to the scoring lines (SPEC "Score check").
public struct EdgeMargins: Sendable, Hashable {
    public var value: Int
    /// How much further out the hole could sit and keep its value, mm (0: the gauge just
    /// touches the line); nil for a miss, which has no line to keep.
    public var margin: Double?
    /// How far the gauge's edge is from touching the next line in, mm; nil for a ten.
    public var toNext: Double?

    /// The check in one plain sentence about the nearest scoring line: "Rör 9-linjen" when
    /// the gauge touches the line its value comes from, "0,1 mm från 10-linjen" when the
    /// next line in is nearer, otherwise how far inside its own line the hole sits.
    public var reading: String {
        if let margin, margin < 0.05 { return "Rör \(value)-linjen" }
        if let toNext, toNext < margin ?? .infinity { return "\(millimetres(toNext)) från \(value + 1)-linjen" }
        return "\(millimetres(margin ?? 0)) innanför \(value)-linjen"
    }
}

/// A short distance the Swedish way: "0,1 mm", and to a hundredth where a tenth would read
/// "0,0" ("0,04 mm").
public func millimetres(_ distance: Double) -> String {
    let digits = distance < 0.05 ? 2 : 1
    return distance.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "sv_SE"))) + " mm"
}

/// How close a hole sits to its lines: its value, how much further out it could sit and
/// keep it, and how far the gauge's edge is from the next line in (SPEC "Score check").
public func edgeMargins(_ shot: Point, caliber: Double) -> EdgeMargins {
    let edge = hypot(shot.x, shot.y) - gauge(for: caliber) / 2
    let value = scoreShot(shot, caliber: caliber).value
    return EdgeMargins(value: value, margin: value > 0 ? ringRadius(value) - edge : nil,
                       toNext: value < 10 ? edge - ringRadius(value + 1) : nil)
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
