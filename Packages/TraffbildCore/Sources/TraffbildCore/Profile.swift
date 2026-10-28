// Gun and shooter profiles and shooting distance (SPEC v4).

import Foundation

/// A gun and the shooter holding it: the gun's precision as the size of a 5-shot group
/// from a rest at 25 m (extreme spread, centre to centre), and the shooter's own hold.
public struct ShooterProfile: Sendable, Hashable {
    /// Expected extreme spread of 5 shots from a round normal group, in sigmas.
    public static let extremeSpreadOfFive = 3.063
    /// The same for 10 shots.
    public static let extremeSpreadOfTen = 3.813

    public var name: String
    public var caliber: Caliber
    /// Extreme spread of a 5-shot group from a rest at 25 m, mm.
    public var groupSize: Double
    /// The shooter's hold spread, sigma per axis at 25 m, mm.
    public var holdSigma: Double
    /// Vertical over horizontal spread.
    public var aspect: Double
    /// Where the group centre sits at 25 m, mm.
    public var offset: Point
    /// Share of shots with three times the spread.
    public var flyerRate: Double

    public init(name: String, caliber: Caliber, groupSize: Double, holdSigma: Double, aspect: Double = 1, offset: Point = .zero,
                flyerRate: Double = 0) {
        self.name = name
        self.caliber = caliber
        self.groupSize = groupSize
        self.holdSigma = holdSigma
        self.aspect = aspect
        self.offset = offset
        self.flyerRate = flyerRate
    }

    /// The gun's own spread at 25 m.
    public var gunSigma: Double { groupSize / Self.extremeSpreadOfFive }

    /// Gun and hold together at 25 m.
    public var sigma: Double { (gunSigma * gunSigma + holdSigma * holdSigma).squareRoot() }

    /// The shooter model at `distance` metres.
    public func model(distance: Double = 25) -> ShooterModel {
        scaled(ShooterModel(sigma: sigma, aspect: aspect, bias: offset, flyerRate: flyerRate), toDistance: distance)
    }
}

/// Spread is angular: at `distance` the spread is sigma at 25 m times distance / 25, and
/// the offset and a fault's pull scale the same way. The 50 m pistol target is the same target.
public func scaled(_ model: ShooterModel, toDistance distance: Double) -> ShooterModel {
    let k = distance / 25
    var result = model
    result.sigma *= k
    result.bias = Point(x: model.bias.x * k, y: model.bias.y * k)
    result.fault?.distance *= k
    return result
}

/// What one change to a profile is worth, in average points per series.
public struct PointGain: Sendable, Hashable {
    public enum Change: Sendable, Hashable, CaseIterable {
        /// 20 % less hold spread.
        case steadierHold
        /// A gun that groups 20 % tighter.
        case tighterGun
        /// The group centred on the aiming point.
        case centred
        /// No flyers.
        case noFlyers
    }

    public var change: Change
    public var points: Double
}

/// Each change's gain over the profile as it is, largest first; all exact.
public func pointGains(_ profile: ShooterProfile, distance: Double = 25) -> [PointGain] {
    let caliber = profile.caliber.diameter
    let base = scoreDistribution(profile.model(distance: distance), caliber: caliber).mean
    return PointGain.Change.allCases.map { change in
        var changed = profile
        switch change {
        case .steadierHold: changed.holdSigma *= 0.8
        case .tighterGun: changed.groupSize *= 0.8
        case .centred: changed.offset = .zero
        case .noFlyers: changed.flyerRate = 0
        }
        return PointGain(change: change, points: scoreDistribution(changed.model(distance: distance), caliber: caliber).mean - base)
    }.sorted { $0.points > $1.points }
}
