// Heat maps: a kernel density of the shots, the levels that hold a share of them, the
// contour lines at those levels and the colour ramp (web/core.js and web/draw.js).

import Foundation

/// Heat maps are shown only from this many shots; under it they are only a smear.
public let heatMapMinimumShots = 10

/// Scott's rule for a 2D Gaussian kernel, kept between 5 and 40 mm.
public func bandwidthFor(_ shots: [Point]) -> Double {
    guard shots.count >= 3 else { return 10 }
    let sigma = groupStats(shots, caliber: 0).sigma.flatMap { $0 > 0 ? $0 : nil } ?? 10
    return min(40, max(5, sigma * pow(Double(shots.count), -1.0 / 6)))
}

/// A kernel density on a square grid `half` mm either side of the centre. `values` is
/// row-major from the top-left cell, in shots per mm² divided by the shot count, so a
/// grid that covers every kernel sums to 1 / cell².
public struct HeatGrid: Sendable {
    public var size: Int
    public var cell: Double
    public var half: Double
    public var bandwidth: Double
    public var values: [Double]
    public var max: Double

    public func value(row: Int, column: Int) -> Double { values[row * size + column] }
}

public func heatGrid(_ shots: [Point], half: Double = 130, cell: Double = 2, bandwidth: Double? = nil) -> HeatGrid {
    let bandwidth = bandwidth ?? bandwidthFor(shots)
    let size = Int(jsRound(2 * half / cell))
    var values = [Double](repeating: 0, count: size * size)
    var largest = 0.0
    if !shots.isEmpty {
        let norm = 1 / (2 * .pi * bandwidth * bandwidth * Double(shots.count))
        let twoH2 = 2 * bandwidth * bandwidth
        for row in 0..<size {
            let y = half - (Double(row) + 0.5) * cell
            for column in 0..<size {
                let x = -half + (Double(column) + 0.5) * cell
                var density = 0.0
                for shot in shots { density += exp(-((x - shot.x) * (x - shot.x) + (y - shot.y) * (y - shot.y)) / twoH2) }
                density *= norm
                values[row * size + column] = density
                largest = Swift.max(largest, density)
            }
        }
    }
    return HeatGrid(size: size, cell: cell, half: half, bandwidth: bandwidth, values: values, max: largest)
}

/// Density levels whose contours enclose the given shares of the actual shots: the
/// density is evaluated at every shot, and the level for 50 % is the one half the shots
/// reach. (The smoothed density's own mass would overstate it: smoothing widens the map.)
public func hitLevels(_ grid: HeatGrid, _ shots: [Point], shares: [Double] = [0.5, 0.8, 0.95]) -> [Double] {
    guard !shots.isEmpty else { return shares.map { _ in 0 } }
    let h2 = 2 * grid.bandwidth * grid.bandwidth
    let norm = 1 / (.pi * h2 * Double(shots.count))
    let atShots = shots.map { p in
        norm * shots.reduce(0) { $0 + exp(-((p.x - $1.x) * (p.x - $1.x) + (p.y - $1.y) * (p.y - $1.y)) / h2) }
    }.sorted(by: >)
    return shares.map { share in atShots[max(0, Int((share * Double(shots.count)).rounded(.up)) - 1)] }
}

/// A straight piece of a contour line, target millimetres (y up).
public struct Segment: Sendable, Hashable {
    public var from: Point
    public var to: Point
}

/// Contour lines of a heat grid at a density `level`, by marching squares on the grid's
/// cell centres.
public func contourSegments(_ grid: HeatGrid, level: Double) -> [Segment] {
    let size = grid.size
    func px(_ column: Double) -> Double { -grid.half + (column + 0.5) * grid.cell }
    func py(_ row: Double) -> Double { grid.half - (row + 0.5) * grid.cell }
    var segments: [Segment] = []
    guard size > 1 else { return segments }
    for row in 0..<(size - 1) {
        for column in 0..<(size - 1) {
            let corners = [grid.value(row: row, column: column), grid.value(row: row, column: column + 1),
                           grid.value(row: row + 1, column: column + 1), grid.value(row: row + 1, column: column)]
            let at = [(Double(column), Double(row)), (Double(column + 1), Double(row)),
                      (Double(column + 1), Double(row + 1)), (Double(column), Double(row + 1))]
            var points: [Point] = []
            for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 0)] where (corners[a] >= level) != (corners[b] >= level) {
                let f = (level - corners[a]) / (corners[b] - corners[a])
                points.append(Point(x: px(at[a].0 + f * (at[b].0 - at[a].0)), y: py(at[a].1 + f * (at[b].1 - at[a].1))))
            }
            var k = 0
            while k + 1 < points.count {
                segments.append(Segment(from: points[k], to: points[k + 1]))
                k += 2
            }
        }
    }
    return segments
}

/// A sequential colour ramp after matplotlib's "magma" (perceptually even, dark to light),
/// with opacity rising with density, so thin spots stay see-through and nothing glows.
/// Components 0-255.
public func heatColor(_ t: Double) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
    if t <= 0.03 { return (0, 0, 0, 0) }
    let stops: [(Double, Double, Double, Double)] = [(0, 0, 0, 4), (0.25, 81, 18, 124), (0.5, 183, 55, 121), (0.75, 252, 137, 97), (1, 252, 253, 191)]
    for i in 1..<stops.count where t <= stops[i].0 {
        let (t0, r0, g0, b0) = stops[i - 1]
        let (t1, r1, g1, b1) = stops[i]
        let f = (t - t0) / (t1 - t0)
        func mix(_ a: Double, _ b: Double) -> UInt8 { UInt8(jsRound(a + (b - a) * f)) }
        return (mix(r0, r1), mix(g0, g1), mix(b0, b1), UInt8(jsRound(255 * 0.62 * pow(t, 0.7))))
    }
    return (252, 253, 191, UInt8(jsRound(255 * 0.62)))
}
