// What breaks the print's symmetry (scripts/photo.swift `deviations`): apart from its
// figures the print is the same all the way round, so each pixel is compared with the
// median of its own ring over a window of angles about 20 mm long. Holes differ, while
// ring lines of any printer's width and slow changes in light do not.

import CoreGraphics
import Foundation

/// The mid-ring radii of the figures 9, 8, 7 and 6 on the axes, mm.
let figureRadii = [37.5, 62.5, 87.5, 112.5]

/// Whether a point (mm from the centre, either y direction) lies where a figure is
/// printed: printers make them 9.5-12 mm tall, mid-ring on the axes.
@inline(__always)
func onFigure(radius: Double, angle: Double, half: Double) -> Bool {
    abs(remainder(angle, .pi / 2)) * radius < half && figureRadii.contains { abs(radius - $0) < half }
}

/// Each pixel's luma minus the running median of its own ring (inside the inner ten, minus
/// the black's median); 0 off the target, on the black's edge and, unless `figures` is set,
/// where the figures are. `maxRadiusMM` reaches 60 mm at least.
func deviations(_ card: Bitmap, pixelsPerMM: Double, maxRadiusMM: Double, figures: Bool = false) -> [Double] {
    let w = card.width, c = Double(w) / 2
    let radialStep = 0.25, angles = 720
    let rows = Int(maxRadiusMM / radialStep) + 1
    var polar = [UInt8](repeating: 0, count: rows * angles)
    for row in 0..<rows {
        let r = Double(row) * radialStep * pixelsPerMM
        for k in 0..<angles {
            let t = Double(k) / Double(angles) * 2 * .pi
            polar[row * angles + k] = UInt8(card.luma(at: CGPoint(x: c + r * cos(t), y: c + r * sin(t))).map { min(255, max(0, $0)) } ?? 0)
        }
    }
    // Inside the inner ten's line the print is ink alone, and a ring there is too short for a
    // median of its own: a hole near the centre fills half of it and would be its own
    // reference, which pushed its fit outward. There each pixel is compared with the black's
    // median 30-60 mm out instead.
    let plainInk = Int((Target.innerTen - 1) / radialStep)
    let inkRows = Int(30 / radialStep)...min(rows - 1, Int(60 / radialStep))
    var inkHistogram = [Int](repeating: 0, count: 256)
    for row in inkRows {
        for k in 0..<angles { inkHistogram[Int(polar[row * angles + k])] += 1 }
    }
    var seenInk = 0
    let ink = inkHistogram.firstIndex { count in
        seenInk += count
        return 2 * seenInk > inkRows.count * angles
    } ?? 0
    // Running median round each ring, from a 256-bin histogram.
    var deviation = [Int16](repeating: 0, count: rows * angles)
    polar.withUnsafeBufferPointer { polar in
        deviation.withUnsafeMutableBufferPointer { deviation in
            var histogram = [Int](repeating: 0, count: 256)
            for row in 0..<plainInk {
                for k in 0..<angles { deviation[row * angles + k] = Int16(Int(polar[row * angles + k]) - ink) }
            }
            for row in plainInk..<rows {
                let r = max(Double(row) * radialStep, 0.5)
                let degrees = min(90, max(10, 20 / r * 180 / .pi))
                let half = Int(degrees * Double(angles) / 360)
                for bin in 0..<256 { histogram[bin] = 0 }
                let base = row * angles
                @inline(__always) func value(_ k: Int) -> Int { Int(polar[base + ((k % angles) + angles) % angles]) }
                for k in -half...half { histogram[value(k)] += 1 }
                let middle = half  // (2 half + 1) samples: the median is the one with `half` below it
                for k in 0..<angles {
                    var seen = 0, median = 0
                    for bin in 0..<256 {
                        seen += histogram[bin]
                        if seen > middle {
                            median = bin
                            break
                        }
                    }
                    deviation[base + k] = Int16(value(k) - median)
                    histogram[value(k - half)] -= 1
                    histogram[value(k + half + 1)] += 1
                }
            }
        }
    }
    let limit = maxRadiusMM * pixelsPerMM
    var out = [Double](repeating: 0, count: w * w)
    for py in 0..<w {
        let dy = Double(py) + 0.5 - c
        for px in 0..<w {
            let dx = Double(px) + 0.5 - c
            let r = hypot(dx, dy)
            guard r <= limit else { continue }
            let mm = r / pixelsPerMM
            if abs(mm - Target.blackRadius) < 0.8 { continue }
            let t = atan2(dy, dx)
            if !figures && onFigure(radius: mm, angle: t, half: 7.5) { continue }
            let row = min(rows - 1, Int((mm / radialStep).rounded()))
            let k = Int((t < 0 ? t + 2 * .pi : t) / (2 * .pi) * Double(angles) + 0.5) % angles
            out[py * w + px] = Double(deviation[row * angles + k])
        }
    }
    return out
}

/// Grows a mask by `radius` pixels (a square, done as two running maxima).
func dilate(_ mask: [Bool], width w: Int, radius: Int) -> [Bool] {
    var rows = [Bool](repeating: false, count: mask.count)
    for y in 0..<w {
        var count = 0
        for x in 0..<(w + radius) {
            if x < w && mask[y * w + x] { count += 1 }
            if x - 2 * radius - 1 >= 0 && mask[y * w + x - 2 * radius - 1] { count -= 1 }
            if x - radius >= 0 && x - radius < w { rows[y * w + x - radius] = count > 0 }
        }
    }
    var out = [Bool](repeating: false, count: mask.count)
    for x in 0..<w {
        var count = 0
        for y in 0..<(w + radius) {
            if y < w && rows[y * w + x] { count += 1 }
            if y - 2 * radius - 1 >= 0 && rows[(y - 2 * radius - 1) * w + x] { count -= 1 }
            if y - radius >= 0 && y - radius < w { out[(y - radius) * w + x] = count > 0 }
        }
    }
    return out
}

/// Groups of marked pixels: pixels within `joinMM` of each other belong together, so
/// the torn fibres round one hole count once. Each group lists its marked pixels.
func groups(_ marked: [Bool], width w: Int, pixelsPerMM: Double, joinMM: Double) -> [[Int]] {
    let joined = joinMM > 0 ? dilate(marked, width: w, radius: Int(joinMM * pixelsPerMM)) : marked
    var seen = [Bool](repeating: false, count: marked.count)
    var result: [[Int]] = []
    for start in 0..<marked.count where marked[start] && !seen[start] {
        var stack = [start], members: [Int] = []
        seen[start] = true
        while let i = stack.popLast() {
            if marked[i] { members.append(i) }
            for dy in -1...1 {
                for dx in -1...1 {
                    let nx = i % w + dx, ny = i / w + dy
                    guard nx >= 0, ny >= 0, nx < w, ny < w else { continue }
                    let n = ny * w + nx
                    if joined[n] && !seen[n] {
                        seen[n] = true
                        stack.append(n)
                    }
                }
            }
        }
        result.append(members)
    }
    return result
}
