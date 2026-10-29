// What a session adds up to (docs/MVP.md, "Stats"): the totals, the holes to check with the
// gauge, where the group sits and how big it is. The sight correction is
// `sightCorrection(_:clickMM:)` on the mean point of impact.

import Foundation

/// A session's numbers: each series' total and the session's, its inner tens and the holes
/// flagged "Kontrollera med mall", the mean point of impact, the group's size outside to
/// outside and its mean radius.
public struct SessionStats: Sendable, Hashable {
    public var seriesTotals: [Int]
    public var total: Int
    public var innerTens: Int
    /// The holes to check with the gauge.
    public var flagged: Int
    public var shots: Int
    /// The mean point of impact, mm from the centre (y up); nil without shots.
    public var mpi: Point?
    /// The widest centre-to-centre distance plus the calibre, mm: the group outside to
    /// outside, as a ruler on the card measures it. Nil below two shots.
    public var groupSize: Double?
    /// The shots' mean distance from their own centre, mm; nil below two shots.
    public var meanRadius: Double?

    /// How far the mean point of impact sits from the centre, mm.
    public var offset: Double? { mpi?.radius }

    /// Where it sits, as a clock reading: "7", "4.30".
    public var clock: String? { mpi.map { clockReading(clockAngle($0)) } }
}

/// The numbers for a session of series, each hole scored in whole micrometres. A series with
/// no holes (all of them taken away) adds no total.
public func sessionStats(_ series: [[Shot]], caliber: Double) -> SessionStats {
    let series = series.filter { !$0.isEmpty }
    let holes = series.flatMap { $0 }
    let scores = holes.map { $0.scored(caliber: caliber) }
    let group = groupStats(holes.map(\.point), caliber: caliber)
    let several = holes.count >= 2
    return SessionStats(
        seriesTotals: series.map { $0.reduce(0) { $0 + $1.scored(caliber: caliber).value } },
        total: scores.reduce(0) { $0 + $1.value },
        innerTens: scores.filter(\.innerTen).count,
        flagged: scores.filter(\.checkWithGauge).count,
        shots: holes.count,
        mpi: group.mpi,
        groupSize: several ? group.extremeSpread.map { $0 + caliber } : nil,
        meanRadius: several ? group.meanRadius : nil)
}
