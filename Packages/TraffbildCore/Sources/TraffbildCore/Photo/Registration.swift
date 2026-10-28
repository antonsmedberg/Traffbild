// Lining a rectified frame up with the accepted card before comparing them. The lock maps
// each frame onto the target plane to a few tenths of a millimetre, but a camera held by hand
// moves between frames and the lock carries its ring correction over: the print can be off
// by a pixel or two at the card's edge, which compared with the accepted card looks like
// change along every printed line. An affine warp with a gain and an offset, fitted by
// Gauss-Newton on the print's edges, takes that out.

import Foundation

/// `current` warped onto `reference`'s pixels (both `size` x `size`, row-major), by the
/// affine map, gain and offset that bring the print's edges in `current` onto those in
/// `reference`, fitted over the pixels marked in `use`. Three Gauss-Newton steps with the
/// reference's gradient for the Jacobian (fixed, so it is summed once).
func aligned(_ current: [Float], to reference: [Float], size: Int, use: [Bool]) -> [Float] {
    let c = Double(size) / 2
    // The reference's slope; pixels on the print's edges carry the alignment.
    var samples: [(i: Int, x: Double, y: Double, gx: Double, gy: Double)] = []
    var k = 0
    for y in 1..<(size - 1) {
        for x in 1..<(size - 1) {
            let i = y * size + x
            guard use[i] else { continue }
            let gx = Double(reference[i + 1] - reference[i - 1]) / 2, gy = Double(reference[i + size] - reference[i - size]) / 2
            guard gx * gx + gy * gy > 25 else { continue }
            k += 1
            if k % 2 == 0 { samples.append((i, Double(x) - c, Double(y) - c, gx, gy)) }
        }
    }
    guard samples.count > 200 else { return current }
    // Parameters: x' = (1 + p0) x + p1 y + p4, y' = p2 x + (1 + p3) y + p5 (pixels from the
    // middle), then gain 1 + p6 and offset p7 on the current's brightness.
    func jacobian(_ s: (i: Int, x: Double, y: Double, gx: Double, gy: Double)) -> [Double] {
        [s.gx * s.x, s.gx * s.y, s.gy * s.x, s.gy * s.y, s.gx, s.gy, Double(reference[s.i]), 1]
    }
    var normal = [[Double]](repeating: [Double](repeating: 0, count: 8), count: 8)
    for s in samples {
        let j = jacobian(s)
        for a in 0..<8 { for b in 0..<8 { normal[a][b] += j[a] * j[b] } }
    }
    func sample(_ image: [Float], _ x: Double, _ y: Double) -> Double? {
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        guard x0 >= 0, y0 >= 0, x0 + 1 < size, y0 + 1 < size else { return nil }
        let fx = x - Double(x0), fy = y - Double(y0), i = y0 * size + x0
        return Double(image[i]) * (1 - fx) * (1 - fy) + Double(image[i + 1]) * fx * (1 - fy) + Double(image[i + size]) * (1 - fx) * fy
            + Double(image[i + size + 1]) * fx * fy
    }
    func warped(_ p: [Double], _ x: Double, _ y: Double) -> (x: Double, y: Double) {
        ((1 + p[0]) * x + p[1] * y + p[4] + c, p[2] * x + (1 + p[3]) * y + p[5] + c)
    }
    var p = [Double](repeating: 0, count: 8)
    for _ in 0..<3 {
        var rhs = [Double](repeating: 0, count: 8)
        for s in samples {
            let w = warped(p, s.x, s.y)
            guard let value = sample(current, w.x, w.y) else { continue }
            let residual = (1 + p[6]) * value + p[7] - Double(reference[s.i])
            let j = jacobian(s)
            for a in 0..<8 { rhs[a] -= j[a] * residual }
        }
        guard let step = solve(normal.enumerated().map { $0.element + [rhs[$0.offset]] }) else { break }
        for a in 0..<8 { p[a] += step[a] }
        if abs(step[4]) + abs(step[5]) < 0.01 { break }
    }
    // A slip of more than a few pixels is not one this can trust.
    guard abs(p[4]) < 6, abs(p[5]) < 6, abs(p[0]) < 0.02, abs(p[1]) < 0.02, abs(p[2]) < 0.02, abs(p[3]) < 0.02 else { return current }
    var out = current
    for y in 0..<size {
        for x in 0..<size {
            let w = warped(p, Double(x) - c, Double(y) - c)
            if let value = sample(current, w.x, w.y) { out[y * size + x] = Float((1 + p[6]) * value + p[7]) }
        }
    }
    return out
}
