// A shooter as a mixture of normal spreads, its exact score distribution, and seeded
// simulation to check it against (web/core.js).

import Foundation

/// A shooter model: the group round `bias` with a round-equivalent spread `sigma` (RMS of
/// both axes, as groupStats and fitModel give it), `aspect` times taller than wide; with
/// probability `flyerRate` a shot has `flyerScale` times the spread; independently, with
/// `fault.probability`, one of the poster's faults moves it `fault.distance` mm toward the
/// middle of `fault.sector`.
public struct ShooterModel: Sendable, Hashable {
    public struct Fault: Sendable, Hashable {
        public var sector: Int
        public var probability: Double
        public var distance: Double

        public init(sector: Int, probability: Double, distance: Double) {
            self.sector = sector
            self.probability = probability
            self.distance = distance
        }
    }

    public var sigma: Double
    public var aspect: Double
    public var bias: Point
    public var flyerRate: Double
    public var flyerScale: Double
    public var fault: Fault?

    public init(sigma: Double, aspect: Double = 1, bias: Point = .zero, flyerRate: Double = 0, flyerScale: Double = 3, fault: Fault? = nil) {
        self.sigma = sigma
        self.aspect = aspect
        self.bias = bias
        self.flyerRate = flyerRate
        self.flyerScale = flyerScale
        self.fault = fault
    }
}

/// The middle of a poster sector as a vector of `distance` mm.
func sectorVector(_ index: Int, _ distance: Double) -> Point {
    let a = sectorCentre(index) * .pi / 180
    return Point(x: distance * sin(a), y: distance * cos(a))
}

/// Horizontal and vertical spread for a round-equivalent `sigma` (RMS of both axes) and an aspect.
func axisSpreads(_ sigma: Double, _ aspect: Double) -> (sx: Double, sy: Double) {
    let sx = sigma * (2 / (1 + aspect * aspect)).squareRoot()
    return (sx, sx * aspect)
}

/// The model's normal components with their weights.
public func modelComponents(_ model: ShooterModel) -> [(weight: Double, mu: Point, cov: Covariance)] {
    let (sx, sy) = axisSpreads(model.sigma, model.aspect)
    let push = model.fault.map { sectorVector($0.sector, $0.distance) } ?? .zero
    let q = model.fault?.probability ?? 0
    var parts: [(weight: Double, mu: Point, cov: Covariance)] = []
    for (k, wf) in [(1.0, 1 - model.flyerRate), (model.flyerScale, model.flyerRate)] {
        for (shift, wq) in [(0.0, 1 - q), (1.0, q)] where wf * wq > 0 {
            parts.append((wf * wq, Point(x: model.bias.x + shift * push.x, y: model.bias.y + shift * push.y),
                          Covariance(xx: (sx * k) * (sx * k), xy: 0, yy: (sy * k) * (sy * k))))
        }
    }
    return parts
}

/// The exact score distribution of a model: one shot's chance of each value, and a
/// series total as the convolution of `shots` independent shots.
public struct ScoreDistribution: Sendable {
    /// Probability of each value 0-10 for one shot.
    public var single: [Double]
    public var innerTen: Double
    public var innerTensPerSeries: Double
    /// Probability of each series total.
    public var total: [Double]
    public var mean: Double
    public var sd: Double
    public var p10: Int
    public var median: Int
    public var p90: Int

    /// The chance of a series total of `k` or more.
    public func atLeast(_ k: Int) -> Double {
        total[min(total.count, max(0, k))...].reduce(0, +)
    }
}

/// No simulation, so a model always gives the same numbers.
public func scoreDistribution(_ model: ShooterModel, caliber: Double, shots: Int = Target.shotsPerSeries) -> ScoreDistribution {
    var single = [Double](repeating: 0, count: 11)
    var innerTen = 0.0
    for part in modelComponents(model) {
        let score = gaussianScore(part.mu, part.cov, caliber: caliber)
        for v in 0...10 { single[v] += part.weight * score.pmf[v] }
        innerTen += part.weight * score.innerTen
    }
    var total = [1.0]
    for _ in 0..<shots {
        var next = [Double](repeating: 0, count: total.count + 10)
        for (t, p) in total.enumerated() {
            for (v, q) in single.enumerated() { next[t + v] += p * q }
        }
        total = next
    }
    let average = total.enumerated().reduce(0) { $0 + $1.element * Double($1.offset) }
    func quantile(_ q: Double) -> Int {
        var cumulative = 0.0
        for (t, p) in total.enumerated() {
            cumulative += p
            if cumulative >= q - 1e-12 { return t }
        }
        return total.count - 1
    }
    let variance = total.enumerated().reduce(0) { $0 + $1.element * (Double($1.offset) - average) * (Double($1.offset) - average) }
    return ScoreDistribution(single: single, innerTen: innerTen, innerTensPerSeries: innerTen * Double(shots), total: total,
                             mean: average, sd: variance.squareRoot(), p10: quantile(0.1), median: quantile(0.5), p90: quantile(0.9))
}

/// A small seeded random generator (mulberry32, as in web/core.js), so a simulation
/// repeats exactly and gives the web page's draws.
public struct SeededRandom: Sendable {
    private var state: UInt32

    public init(seed: UInt32) {
        state = seed
    }

    /// A uniform draw in [0, 1).
    public mutating func next() -> Double {
        state = state &+ 0x6D2B_79F5
        var t = state
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }

    /// A uniform draw in [low, high).
    public mutating func next(in low: Double, _ high: Double) -> Double {
        low + (high - low) * next()
    }

    /// A standard normal draw (Box-Muller).
    public mutating func normal() -> Double {
        let radius = (-2 * log(1 - next())).squareRoot()
        return radius * cos(2 * .pi * next())
    }
}

/// One shot drawn from a model (modelComponents describes the mixture).
public func simulateShot(_ model: ShooterModel, _ random: inout SeededRandom) -> Point {
    let (sx, sy) = axisSpreads(model.sigma, model.aspect)
    let k = random.next() < model.flyerRate ? model.flyerScale : 1
    var push = Point.zero
    if let fault = model.fault, random.next() < fault.probability {
        push = sectorVector(fault.sector, fault.distance)
    }
    let x = model.bias.x + push.x + random.normal() * sx * k
    let y = model.bias.y + push.y + random.normal() * sy * k
    return Point(x: x, y: y)
}

/// Many simulated series, to check scoreDistribution against.
public struct SimulatedSeries: Sendable {
    public var totals: [Int]
    public var mean: Double
    public var sd: Double
    public var median: Int
    public var p10: Int
    public var p90: Int
    public var best: Int
    public var innerTensPerSeries: Double
    public var perValue: [Double]
    public var histogram: [Int]
}

public func simulateSeries(_ model: ShooterModel, caliber: Double, series: Int = 1000, shots: Int = Target.shotsPerSeries,
                           seed: UInt32 = 1) -> SimulatedSeries {
    var random = SeededRandom(seed: seed)
    var totals = [Int](repeating: 0, count: series)
    var innerTens = 0
    var perValue = [Int](repeating: 0, count: 11)
    for s in 0..<series {
        var total = 0
        for _ in 0..<shots {
            let result = scoreShot(simulateShot(model, &random), caliber: caliber)
            total += result.value
            perValue[result.value] += 1
            if result.innerTen { innerTens += 1 }
        }
        totals[s] = total
    }
    let sorted = totals.sorted()
    let average = mean(totals.map(Double.init))
    var histogram = [Int](repeating: 0, count: shots * 10 + 1)
    for total in totals { histogram[total] += 1 }
    let squares = totals.reduce(0) { $0 + (Double($1) - average) * (Double($1) - average) }
    return SimulatedSeries(totals: totals, mean: average, sd: (squares / Double(max(1, series - 1))).squareRoot(),
                           median: sorted[series / 2], p10: sorted[series / 10], p90: sorted[series * 9 / 10], best: sorted[series - 1],
                           innerTensPerSeries: Double(innerTens) / Double(series),
                           perValue: perValue.map { Double($0) / Double(series * shots) }, histogram: histogram)
}

/// A shooter model fitted to real series.
public struct FittedModel: Sendable {
    public var sigma: Double
    public var sigmaInterval: SpreadInterval
    /// Vertical over horizontal spread.
    public var aspect: Double
    /// The centre of all shots.
    public var bias: Point
    public var shots: Int
    public var series: Int
}

/// `sigma` is the pooled spread of each series round its own centre (so a sight change
/// between series does not count as spread), with its 95 % interval.
public func fitModel(_ seriesList: [[Point]]) -> FittedModel? {
    let all = seriesList.flatMap { $0 }
    guard all.count >= 3 else { return nil }
    var ssx = 0.0
    var ssy = 0.0
    var freedom = 0
    for shots in seriesList where shots.count >= 2 {
        let c = centre(of: shots)
        for s in shots {
            ssx += (s.x - c.x) * (s.x - c.x)
            ssy += (s.y - c.y) * (s.y - c.y)
        }
        freedom += shots.count - 1
    }
    guard freedom > 0, ssx > 0 else { return nil }
    let interval = spreadInterval(ssx + ssy, dof: Double(2 * freedom))
    return FittedModel(sigma: interval.sigma, sigmaInterval: interval, aspect: (ssy / ssx).squareRoot(), bias: centre(of: all),
                       shots: all.count, series: seriesList.count)
}

/// Average points per series for a range of spreads, all else in the model fixed (exact).
public func expectedByScatter(_ model: ShooterModel, caliber: Double, sigmas: [Double]) -> [(sigma: Double, mean: Double)] {
    sigmas.map { sigma in
        var changed = model
        changed.sigma = sigma
        return (sigma, scoreDistribution(changed, caliber: caliber).mean)
    }
}
