// The centre cards the board can show, as SPEC.md measures them: GESAB's square card (the
// default), SPORTEC's with its corners cut and a half-round tab standing out of each cut,
// and Krüger's orange and GES's grey cards with deeper cuts. The print stops at the cut.

import CoreGraphics
import Foundation
import TraffbildCore

public enum BoardSheet: String, CaseIterable, Sendable, Identifiable {
    case gesab = "centre-gesab"
    case sportec = "centre-sportec"
    case kruegerOrange = "centre-krueger-orange"
    case gesGrey = "centre-ges-grey"

    public var id: String { rawValue }

    /// The card's name in the picker.
    public var name: String {
        switch self {
        case .gesab: "GESAB"
        case .sportec: "SPORTEC"
        case .kruegerOrange: "Krüger orange"
        case .gesGrey: "GES grå"
        }
    }

    /// The maker alone, where space is short.
    public var shortName: String {
        switch self {
        case .gesab: "GESAB"
        case .sportec: "SPORTEC"
        case .kruegerOrange: "Krüger"
        case .gesGrey: "GES"
        }
    }

    /// Width and height, mm.
    public var size: CGSize {
        switch self {
        case .gesab: CGSize(width: 252, height: 259)
        case .sportec: CGSize(width: 254, height: 260)
        case .kruegerOrange: CGSize(width: 255, height: 260)
        case .gesGrey: CGSize(width: 252.5, height: 259)
        }
    }

    /// How far each corner is cut along both edges, at 45 degrees, mm; 0 for square corners.
    var chamfer: Double {
        switch self {
        case .gesab: 0
        case .sportec: 36
        case .kruegerOrange, .gesGrey: 45
        }
    }

    /// The radius of the half-round tab standing out of the middle of each cut, mm.
    var tab: Double { self == .sportec ? 7.5 : 0 }

    /// The rectangle the card fills, centred on the target.
    public var rect: CGRect {
        CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
    }

    /// The card's edge, mm from the target centre, y up, counter-clockwise from the bottom
    /// edge; each tab as 24 chords, within 0.02 mm of its arc.
    public var outline: [Point] {
        let (w, h, c) = (size.width / 2, size.height / 2, chamfer)
        guard c > 0 else { return [Point(x: -w, y: -h), Point(x: w, y: -h), Point(x: w, y: h), Point(x: -w, y: h)] }
        // Each cut from where it leaves one edge to where it meets the next, going round.
        let cuts = [(Point(x: w - c, y: -h), Point(x: w, y: -h + c)), (Point(x: w, y: h - c), Point(x: w - c, y: h)),
                    (Point(x: -w + c, y: h), Point(x: -w, y: h - c)), (Point(x: -w, y: -h + c), Point(x: -w + c, y: -h))]
        var points: [Point] = []
        for (a, b) in cuts {
            points.append(a)
            if tab > 0 {
                let mid = Point(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let along = atan2(b.y - a.y, b.x - a.x)
                // From the cut's near side round the outside (to the right of the way round) to its far side.
                let steps = 24
                for k in 0...steps {
                    let angle = along + .pi + Double(k) / Double(steps) * .pi
                    points.append(Point(x: mid.x + tab * cos(angle), y: mid.y + tab * sin(angle)))
                }
            }
            points.append(b)
        }
        return points
    }

    /// The outline as a closed path, for clipping the print.
    public var path: CGPath {
        let path = CGMutablePath()
        path.addLines(between: outline.map { CGPoint(x: $0.x, y: $0.y) })
        path.closeSubpath()
        return path
    }

    /// Whether a point (mm, y up) lies on the card.
    public func contains(_ point: Point) -> Bool {
        path.contains(CGPoint(x: point.x, y: point.y))
    }
}
