// Group statistics and the tests that say whether a pattern is more than chance.

import Foundation

func mean(_ values: [Double]) -> Double {
    values.reduce(0, +) / Double(values.count)
}

func centre(of points: [Point]) -> Point {
    Point(x: mean(points.map(\.x)), y: mean(points.map(\.y)))
}

/// A spread estimate and its chi-square interval.
public struct SpreadInterval: Sendable, Hashable {
    public var sigma: Double
    public var low: Double
    public var high: Double
    public var dof: Double
}

/// A spread estimate from a sum of squares with `dof` degrees of freedom, and its chi-square interval.
public func spreadInterval(_ sumSquares: Double, dof: Double, level: Double = 0.95) -> SpreadInterval {
    let sigma = (sumSquares / dof).squareRoot()
    let tail = (1 - level) / 2
    return SpreadInterval(sigma: sigma,
                          low: sigma * (dof / Special.chi2Quantile(1 - tail, dof)).squareRoot(),
                          high: sigma * (dof / Special.chi2Quantile(tail, dof)).squareRoot(),
                          dof: dof)
}

/// An ellipse in target millimetres (y up); `angle` is the major axis's direction, radians from +x.
public struct TargetEllipse: Sendable, Hashable {
    public var cx: Double
    public var cy: Double
    public var rx: Double
    public var ry: Double
    public var angle: Double

    public init(cx: Double, cy: Double, rx: Double, ry: Double, angle: Double) {
        self.cx = cx
        self.cy = cy
        self.rx = rx
        self.ry = ry
        self.angle = angle
    }

    /// Points round the ellipse.
    public func points(count: Int = 96) -> [Point] {
        (0..<count).map { k in
            let t = 2 * Double.pi * Double(k) / Double(count)
            let x = rx * cos(t)
            let y = ry * sin(t)
            return Point(x: cx + x * cos(angle) - y * sin(angle), y: cy + x * sin(angle) + y * cos(angle))
        }
    }
}

/// The ellipse {p : (p - centre)^T M^-1 (p - centre) <= 1}.
public func ellipseOf(_ centre: Point, _ m: Covariance) -> TargetEllipse {
    let half = (((m.xx - m.yy) / 2) * ((m.xx - m.yy) / 2) + m.xy * m.xy).squareRoot()
    let mid = (m.xx + m.yy) / 2
    return TargetEllipse(cx: centre.x, cy: centre.y, rx: (mid + half).squareRoot(), ry: max(0, mid - half).squareRoot(),
                   angle: 0.5 * atan2(2 * m.xy, m.xx - m.yy))
}

/// Score and shape of a group. `sigma` is the pooled per-axis spread round the group
/// centre with 2(n - 1) degrees of freedom, with its 95 % interval; `cov` the sample
/// covariance; `cep50` the radius holding half the shots of a round group (1.1774 sigma).
public struct GroupStats: Sendable {
    public var n: Int
    public var scores: [ShotScore]
    public var total: Int
    public var innerTens: Int
    public var mpi: Point?
    public var offset: Double?
    public var direction: Double?
    public var extremeSpread: Double?
    public var meanRadius: Double?
    public var cov: Covariance?
    public var sdX: Double?
    public var sdY: Double?
    public var sigma: Double?
    public var sigmaInterval: SpreadInterval?
    public var cep50: Double?
}

public func groupStats(_ shots: [Point], caliber: Double) -> GroupStats {
    let n = shots.count
    let scores = shots.map { scoreShot($0, caliber: caliber) }
    var stats = GroupStats(n: n, scores: scores, total: scores.reduce(0) { $0 + $1.value }, innerTens: scores.filter(\.innerTen).count)
    guard n > 0 else { return stats }
    let mpi = centre(of: shots)
    var extremeSpread = 0.0
    for i in 0..<n {
        for j in (i + 1)..<n {
            extremeSpread = max(extremeSpread, hypot(shots[i].x - shots[j].x, shots[i].y - shots[j].y))
        }
    }
    stats.mpi = mpi
    stats.offset = hypot(mpi.x, mpi.y)
    stats.direction = clockAngle(mpi)
    stats.extremeSpread = extremeSpread
    stats.meanRadius = mean(shots.map { hypot($0.x - mpi.x, $0.y - mpi.y) })
    guard n >= 2 else { return stats }
    let sxx = shots.reduce(0) { $0 + ($1.x - mpi.x) * ($1.x - mpi.x) }
    let syy = shots.reduce(0) { $0 + ($1.y - mpi.y) * ($1.y - mpi.y) }
    let sxy = shots.reduce(0) { $0 + ($1.x - mpi.x) * ($1.y - mpi.y) }
    let interval = spreadInterval(sxx + syy, dof: Double(2 * (n - 1)))
    stats.cov = Covariance(xx: sxx / Double(n - 1), xy: sxy / Double(n - 1), yy: syy / Double(n - 1))
    stats.sdX = (sxx / Double(n - 1)).squareRoot()
    stats.sdY = (syy / Double(n - 1)).squareRoot()
    stats.sigma = interval.sigma
    stats.sigmaInterval = interval
    stats.cep50 = 1.1774 * interval.sigma
    return stats
}

/// Does the group centre sit off the aiming point by more than chance?
public struct CentreTest: Sendable {
    public enum Kind: Sendable { case tooFew, centred, offset }
    public enum Method: Sendable { case round, hotelling }

    /// The interval of directions the true centre may lie in, clock degrees.
    public struct Direction: Sendable, Hashable {
        public var angle: Double
        public var from: Double
        public var to: Double
    }

    public var kind: Kind
    /// Shots, or series centres for a pooled test.
    public var n: Int
    public var needed = 3
    public var method: Method?
    public var p: Double?
    public var significant = false
    /// The 95 % region for the true centre.
    public var region: TargetEllipse?
    /// The 95 % region where the next shot lands.
    public var prediction: TargetEllipse?
    public var direction: Direction?
    /// How many series a pooled test ran on.
    public var series: Int?
}

/// Under the usual round-spread model the centre of n shots is N(mu, sigma²/n I) and the
/// pooled sigma has 2(n - 1) degrees of freedom, so n|m|² / (2 s²) ~ F(2, 2(n - 1)) when
/// mu = 0. From 10 shots the full covariance is used instead (Hotelling's T², F(2, n - 2)).
/// Returns the p-value, the 95 % confidence region for the true centre, the 95 % region
/// where the next shot lands, and, when the offset is significant, the interval of directions.
public func centreTest(_ shots: [Point], level: Double = 0.95) -> CentreTest {
    let n = shots.count
    guard n >= 3 else { return CentreTest(kind: .tooFew, n: n) }
    let m = centre(of: shots)
    let sxx = shots.reduce(0) { $0 + ($1.x - m.x) * ($1.x - m.x) }
    let syy = shots.reduce(0) { $0 + ($1.y - m.y) * ($1.y - m.y) }
    let sxy = shots.reduce(0) { $0 + ($1.x - m.x) * ($1.y - m.y) }
    let nd = Double(n)
    let p: Double
    let region: TargetEllipse
    let prediction: TargetEllipse
    let method: CentreTest.Method
    if n >= 10 {
        method = .hotelling
        let s = Covariance(xx: sxx / (nd - 1), xy: sxy / (nd - 1), yy: syy / (nd - 1))
        let det = s.xx * s.yy - s.xy * s.xy
        let t2 = nd * (m.x * (s.yy * m.x - s.xy * m.y) + m.y * (s.xx * m.y - s.xy * m.x)) / det
        p = 1 - Special.fCdf((nd - 2) / (2 * (nd - 1)) * t2, 2, nd - 2)
        let f = Special.fQuantile(level, 2, nd - 2)
        region = ellipseOf(m, s.scaled(2 * (nd - 1) * f / ((nd - 2) * nd)))
        prediction = ellipseOf(m, s.scaled(2 * (nd + 1) * (nd - 1) * f / (nd * (nd - 2))))
    } else {
        method = .round
        let s2 = (sxx + syy) / (2 * (nd - 1))
        p = 1 - Special.fCdf(nd * (m.x * m.x + m.y * m.y) / (2 * s2), 2, 2 * (nd - 1))
        let f = Special.fQuantile(level, 2, 2 * (nd - 1))
        let r = (2 * s2 * f / nd).squareRoot()
        let rp = (2 * s2 * (1 + 1 / nd) * f).squareRoot()
        region = TargetEllipse(cx: m.x, cy: m.y, rx: r, ry: r, angle: 0)
        prediction = TargetEllipse(cx: m.x, cy: m.y, rx: rp, ry: rp, angle: 0)
    }
    let significant = p < 1 - level
    var direction: CentreTest.Direction?
    if significant {
        let angle = clockAngle(m)
        let offsets = region.points(count: 360).map { (clockAngle($0) - angle + 540).truncatingRemainder(dividingBy: 360) - 180 }
        direction = CentreTest.Direction(angle: angle,
                                         from: (angle + offsets.min()! + 360).truncatingRemainder(dividingBy: 360),
                                         to: (angle + offsets.max()! + 360).truncatingRemainder(dividingBy: 360))
    }
    return CentreTest(kind: significant ? .offset : .centred, n: n, method: method, p: p, significant: significant,
                      region: region, prediction: prediction, direction: direction)
}

/// The centre test for shots pooled from several series: a sight change or a new day
/// moves a whole series, so the series centres are the independent observations and
/// the test runs on them (F(2, 2(k - 1)) for k series). No region for single shots.
public func pooledCentreTest(_ seriesList: [[Point]]) -> CentreTest {
    let centres = seriesList.filter { $0.count >= 2 }.map(centre(of:))
    guard centres.count >= 3 else { return CentreTest(kind: .tooFew, n: centres.count) }
    var result = centreTest(centres)
    result.prediction = nil
    result.series = centres.count
    return result
}

/// The largest offset of the true centre that the 95 % region still allows, mm.
public func largestOffset(_ test: CentreTest) -> Double? {
    test.region.map { region in region.points(count: 180).map { hypot($0.x, $0.y) }.max() ?? 0 }
}

/// A shot that stands out from the rest of its group.
public struct Flyer: Sendable, Hashable {
    public var index: Int
    public var p: Double
    public var distance: Double
}

/// Each shot's distance from the centre of the others, and how unlikely that distance is
/// from a round normal group: d² / (2 s² (1 + 1/(n-1))) ~ F(2, 2(n - 2)).
private func leaveOneOut(_ shots: [Point]) -> [(p: Double, distance: Double)] {
    let nd = Double(shots.count)
    return shots.indices.map { index in
        let others = shots.indices.filter { $0 != index }.map { shots[$0] }
        let m = centre(of: others)
        let s2 = others.reduce(0) { $0 + ($1.x - m.x) * ($1.x - m.x) + ($1.y - m.y) * ($1.y - m.y) } / (2 * (nd - 2))
        let shot = shots[index]
        let d2 = (shot.x - m.x) * (shot.x - m.x) + (shot.y - m.y) * (shot.y - m.y)
        return (1 - Special.fCdf(d2 / (2 * s2 * (1 + 1 / (nd - 1))), 2, 2 * (nd - 2)), d2.squareRoot())
    }
}

/// Shots that stand out from the rest of the group: leave each out, and compare its
/// distance from the others' centre with their spread. A shot is flagged below 0.05/n
/// (Bonferroni), so a series of five raises a false flyer less than one time in twenty.
public func flyerTest(_ shots: [Point]) -> [Flyer] {
    guard shots.count >= 5 else { return [] }
    let n = Double(shots.count)
    return leaveOneOut(shots).enumerated().compactMap { index, test in
        test.p < 0.05 / n ? Flyer(index: index, p: test.p, distance: test.distance) : nil
    }
}

/// The smallest leave-one-out p-value times the number of shots (Bonferroni): the p-value
/// to read as a verdict, under 0.05 exactly when `flyerTest` flags a shot.
public func flyerP(_ shots: [Point]) -> Double? {
    guard shots.count >= 5 else { return nil }
    return min(1, (leaveOneOut(shots).map(\.p).min() ?? 1) * Double(shots.count))
}

/// Do these shots lean one way round the aiming point, or are their directions spread evenly?
public struct Rayleigh: Sendable, Hashable {
    public var n: Int
    public var p: Double
    /// Mean resultant length.
    public var r: Double
    /// Mean direction, clock degrees.
    public var direction: Double?
}

/// Rayleigh test with the p-value of Zar 1999, eq. 27.4: positive and accurate for every R,
/// unlike the series expansion, which turns negative for tight leans.
public func rayleighTest(_ shots: [Point]) -> Rayleigh {
    let units = shots.filter { hypot($0.x, $0.y) > 0 }.map { shot in
        let r = hypot(shot.x, shot.y)
        return Point(x: shot.x / r, y: shot.y / r)
    }
    let n = units.count
    guard n >= 5 else { return Rayleigh(n: n, p: 1, r: 0, direction: nil) }
    let c = centre(of: units)
    let r = hypot(c.x, c.y)
    let nd = Double(n)
    let rn = nd * r
    let p = exp((1 + 4 * nd + 4 * (nd * nd - rn * rn)).squareRoot() - (1 + 2 * nd))
    return Rayleigh(n: n, p: min(1, p), r: r, direction: clockAngle(c))
}
