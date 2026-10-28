// The chance of a shot landing inside a circle, and what a measured hole scores.

import Foundation

/// A 2 x 2 covariance in mm².
public struct Covariance: Sendable, Hashable {
    public var xx: Double
    public var xy: Double
    public var yy: Double

    public init(xx: Double, xy: Double, yy: Double) {
        self.xx = xx
        self.xy = xy
        self.yy = yy
    }

    /// A round spread with `sigma` mm on each axis.
    public static func round(_ sigma: Double) -> Covariance {
        Covariance(xx: sigma * sigma, xy: 0, yy: sigma * sigma)
    }

    func scaled(_ k: Double) -> Covariance { Covariance(xx: xx * k, xy: xy * k, yy: yy * k) }
}

/// P(|X| <= R) for X ~ N(m, sigma² I) with |m| = d: the Rice distribution's CDF (one minus
/// Marcum's Q1). Integrated with Simpson's rule in units of sigma over the band where
/// the integrand x e^-(x-a)²/2 e^-ax I0(ax) is not negligible.
public func riceCdf(_ d: Double, _ sigma: Double, _ radius: Double) -> Double {
    if radius <= 0 { return 0 }
    if !(sigma > 0) { return d <= radius ? 1 : 0 }
    let a = d / sigma
    let b = radius / sigma
    let lo = max(0, a - 12)
    let hi = min(b, a + 12)
    if hi <= lo { return b >= a + 12 ? 1 : 0 }
    let steps = 2 * Int((max(100, (hi - lo) / 0.02) / 2).rounded(.up))
    let h = (hi - lo) / Double(steps)
    func f(_ x: Double) -> Double { x * exp(-(x - a) * (x - a) / 2) * Special.besselI0Scaled(a * x) }
    var sum = f(lo) + f(hi)
    for i in 1..<steps { sum += Double(i % 2 == 1 ? 4 : 2) * f(lo + Double(i) * h) }
    return min(1, max(0, sum * h / 3))
}

/// P(|X| <= R) for X ~ N(mu, cov): the chance a shot from this spread lands within R of
/// the target centre. Along each ray from the centre the radial integral has a closed
/// form (erf); the angle is integrated with the periodic trapezoid rule, which converges
/// geometrically. A circular spread goes through `riceCdf`.
public func discProbability(_ mu: Point, _ cov: Covariance, _ radius: Double) -> Double {
    let (xx, xy, yy) = (cov.xx, cov.xy, cov.yy)
    let trace = xx + yy
    if abs(xy) <= 1e-12 * trace && abs(xx - yy) <= 1e-9 * trace {
        return riceCdf(hypot(mu.x, mu.y), xx.squareRoot(), radius)
    }
    let det = xx * yy - xy * xy
    let ixx = yy / det
    let ixy = -xy / det
    let iyy = xx / det
    let D = mu.x * (ixx * mu.x + ixy * mu.y) + mu.y * (ixy * mu.x + iyy * mu.y)
    let smallest = max(1e-12, trace / 2 - (((xx - yy) / 2) * ((xx - yy) / 2) + xy * xy).squareRoot()).squareRoot()
    let reach = max(hypot(mu.x, mu.y), smallest)
    let steps = min(16384, max(512, Int((2 * .pi * reach / (0.2 * smallest)).rounded(.up))))
    var sum = 0.0
    for k in 0..<steps {
        let t = 2 * .pi * (Double(k) + 0.5) / Double(steps)
        let ux = cos(t)
        let uy = sin(t)
        let A = ux * (ixx * ux + ixy * uy) + uy * (ixy * ux + iyy * uy)
        let B = ux * (ixx * mu.x + ixy * mu.y) + uy * (ixy * mu.x + iyy * mu.y)
        let m = B / A
        let s = (A / 2).squareRoot()
        let radial = (exp(-A * m * m / 2) - exp(-A * (radius - m) * (radius - m) / 2)) / A
            + m * (Double.pi / (2 * A)).squareRoot() * Special.erfDifference(s * (radius - m), -s * m)
        sum += exp(-(D - B * B / A) / 2) * radial
    }
    return min(1, max(0, sum / Double(steps) / det.squareRoot()))
}

/// Probabilities of each value 0-10 and of an inner ten for a shot from N(mu, cov).
public func gaussianScore(_ mu: Point, _ cov: Covariance, caliber: Double) -> (pmf: [Double], innerTen: Double) {
    let rb = gauge(for: caliber) / 2
    var atLeast = [1.0]
    for value in 1...10 { atLeast.append(discProbability(mu, cov, ringRadius(value) + rb)) }
    atLeast.append(0)
    let pmf = (0...10).map { max(0, atLeast[$0] - atLeast[$0 + 1]) }
    return (pmf, discProbability(mu, cov, Target.innerTen + rb))
}

/// What a measured hole scores when its centre is known only to within its sd.
public struct MeasuredScore: Sendable, Hashable {
    /// The score of the measured centre.
    public var value: Int
    public var innerTen: Bool
    /// Probability of each value 0-10.
    public var pmf: [Double]
    public var innerTenProbability: Double
    /// The point value has less than 95 % probability: shown as "10?".
    public var doubtful: Bool
    /// Values with 5 % or more, most likely first.
    public var alternatives: [Int]
}

/// What a measured hole scores when its centre is only known to within `sd` mm (one
/// standard deviation, circular): the probability of each value. `value` is the score of
/// the measured centre; `doubtful` when that value has less than 95 % probability.
public func measuredScore(_ shot: Point, caliber: Double, sd: Double = 0) -> MeasuredScore {
    let point = scoreShot(shot, caliber: caliber)
    guard sd > 0 else {
        var pmf = [Double](repeating: 0, count: 11)
        pmf[point.value] = 1
        return MeasuredScore(value: point.value, innerTen: point.innerTen, pmf: pmf, innerTenProbability: point.innerTen ? 1 : 0,
                             doubtful: false, alternatives: [point.value])
    }
    let (pmf, innerTen) = gaussianScore(shot, .round(sd), caliber: caliber)
    let alternatives = pmf.enumerated().filter { $0.element >= 0.05 }
        .sorted { $0.element != $1.element ? $0.element > $1.element : $0.offset < $1.offset }
        .map(\.offset)
    return MeasuredScore(value: point.value, innerTen: point.innerTen, pmf: pmf, innerTenProbability: innerTen,
                         doubtful: pmf[point.value] < 0.95, alternatives: alternatives)
}

public extension Shot {
    /// This hole's score with its own uncertainty.
    func score(caliber: Double) -> MeasuredScore {
        measuredScore(point, caliber: caliber, sd: sd)
    }
}
