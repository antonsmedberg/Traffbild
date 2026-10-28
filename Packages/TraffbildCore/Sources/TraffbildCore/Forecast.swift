// Progress forecast (SPEC v4): the trend of each series' own spread over time, carried
// forward with an 80 % prediction band and turned into points per series.

import Foundation

/// A series with the day it was shot.
public struct DatedSeries: Sendable, Hashable {
    public var date: Date
    public var shots: [Point]

    public init(date: Date, shots: [Point]) {
        self.date = date
        self.shots = shots
    }
}

public enum ProgressForecast: Sendable {
    /// Not enough data yet: how many more series, series on how many more days, and how
    /// many more weeks the series must span.
    case needsMore(series: Int, days: Int, weeks: Int)
    case trend(ProgressTrend)
}

public struct ProgressTrend: Sendable {
    /// One series' spread round its own centre.
    public struct Observation: Sendable, Hashable {
        public var weeks: Double
        public var sigma: Double
    }

    /// A forecast `weeksAhead` after the last series: the spread and its 80 % band, and
    /// the average points per series they give for a centred group.
    public struct Step: Sendable, Hashable {
        public var weeksAhead: Double
        public var weeks: Double
        public var sigma: Double
        public var sigmaLow: Double
        public var sigmaHigh: Double
        public var points: Double
        /// Points at the band's wide end (fewer points).
        public var pointsLow: Double
        /// Points at the band's tight end (more points).
        public var pointsHigh: Double
    }

    public var observations: [Observation]
    /// log sigma = intercept + slope * weeks.
    public var intercept: Double
    public var slope: Double
    public var residualSD: Double
    public var dof: Int
    public var steps: [Step]

    /// The fitted spread at `weeks` after the first series.
    public func sigma(atWeeks weeks: Double) -> Double { exp(intercept + slope * weeks) }

    /// How much the spread changes per week on the trend, as a share (-0.02 is 2 % tighter each week).
    public var weeklyChange: Double { exp(slope) - 1 }
}

public enum Forecast {
    public static let minimumSeries = 4
    public static let minimumDays = 2
    public static let minimumShots = 3
    /// Weeks from the first series to the last before any forecast.
    public static let minimumSpan = 2.0
    /// Kept only up to the data's span: beyond that a trend line says nothing.
    public static let weeksAhead: [Double] = [2, 4, 8, 12]
    public static let band = 0.8
}

/// Per series s_i = sqrt(sum of squares round its own centre / (2 (n_i - 1))), t_i in weeks
/// since the first series; log s_i = a + b t_i by least squares, and the 80 % prediction
/// interval from Student's t with n - 2 degrees of freedom. Needs 4 series on 2 days spread
/// over at least two weeks, and looks no further ahead than the data reaches back.
public func progressForecast(_ series: [DatedSeries], caliber: Double, calendar: Calendar = .current) -> ProgressForecast {
    let usable = series.filter { $0.shots.count >= Forecast.minimumShots }.sorted { $0.date < $1.date }
    let spreads: [(date: Date, sigma: Double)] = usable.compactMap { entry in
        let c = centre(of: entry.shots)
        let squares = entry.shots.reduce(0) { $0 + ($1.x - c.x) * ($1.x - c.x) + ($1.y - c.y) * ($1.y - c.y) }
        let sigma = (squares / Double(2 * (entry.shots.count - 1))).squareRoot()
        // A series with every hole in one spot has no spread to take the log of.
        return sigma > 0 ? (entry.date, sigma) : nil
    }
    let days = Set(spreads.map { calendar.startOfDay(for: $0.date) }).count
    guard spreads.count >= Forecast.minimumSeries, days >= Forecast.minimumDays, let first = spreads.first?.date else {
        return .needsMore(series: max(0, Forecast.minimumSeries - spreads.count), days: max(0, Forecast.minimumDays - days), weeks: 0)
    }
    let week = 7.0 * 24 * 3600
    let observations = spreads.map { ProgressTrend.Observation(weeks: $0.date.timeIntervalSince(first) / week, sigma: $0.sigma) }
    let span = observations.last?.weeks ?? 0
    guard span >= Forecast.minimumSpan else {
        return .needsMore(series: 0, days: 0, weeks: Int((Forecast.minimumSpan - span).rounded(.up)))
    }
    let n = Double(observations.count)
    let ts = observations.map(\.weeks)
    let ys = observations.map { log($0.sigma) }
    let tMean = mean(ts)
    let yMean = mean(ys)
    let sxx = ts.reduce(0) { $0 + ($1 - tMean) * ($1 - tMean) }
    let sxy = zip(ts, ys).reduce(0) { $0 + ($1.0 - tMean) * ($1.1 - yMean) }
    let slope = sxy / sxx
    let intercept = yMean - slope * tMean
    let residuals = zip(ts, ys).map { $0.1 - (intercept + slope * $0.0) }
    let dof = observations.count - 2
    let residualSD = (residuals.reduce(0) { $0 + $1 * $1 } / Double(dof)).squareRoot()
    let t = Special.studentTQuantile(1 - (1 - Forecast.band) / 2, Double(dof))
    let last = ts.last ?? 0
    func points(_ sigma: Double) -> Double { scoreDistribution(ShooterModel(sigma: sigma), caliber: caliber).mean }
    let steps = Forecast.weeksAhead.filter { $0 <= span }.map { ahead in
        let at = last + ahead
        let fitted = intercept + slope * at
        let half = t * residualSD * (1 + 1 / n + (at - tMean) * (at - tMean) / sxx).squareRoot()
        let sigma = exp(fitted)
        let low = exp(fitted - half)
        let high = exp(fitted + half)
        return ProgressTrend.Step(weeksAhead: ahead, weeks: at, sigma: sigma, sigmaLow: low, sigmaHigh: high,
                                  points: points(sigma), pointsLow: points(high), pointsHigh: points(low))
    }
    return .trend(ProgressTrend(observations: observations, intercept: intercept, slope: slope, residualSD: residualSD, dof: dof, steps: steps))
}
