// What the board marks on top of the card, as the drawn target does: the shot just fired,
// the hole being checked, holes in doubt, and the group's centre with its two 95 % regions.
// They are drawn into a transparent texture on a sheet just in front of the card, unlit,
// so their colours read the same however the card is turned.

import CoreGraphics
import TraffbildCore

public struct BoardMarks: Sendable, Hashable {
    public struct Ring: Sendable, Hashable {
        public enum Style: Sendable, Hashable {
            /// The shot just fired (range-flag red), round the gauge.
            case live
            /// The hole being checked (blue), round the gauge.
            case selected
            /// A value in doubt: the gauge itself, amber and dashed.
            case doubtful
        }

        public var centre: Point
        /// The scoring gauge's radius, mm.
        public var gauge: Double
        public var style: Style

        public init(centre: Point, gauge: Double, style: Style) {
            self.centre = centre
            self.gauge = gauge
            self.style = style
        }
    }

    public var rings: [Ring]
    /// The group's centre (a red cross).
    public var centre: Point?
    /// Where the group's true centre lies with 95 % certainty (blue, filled).
    public var region: TargetEllipse?
    /// Where 95 % of the next shots land (blue, dashed).
    public var prediction: TargetEllipse?

    public init(rings: [Ring] = [], centre: Point? = nil, region: TargetEllipse? = nil, prediction: TargetEllipse? = nil) {
        self.rings = rings
        self.centre = centre
        self.region = region
        self.prediction = prediction
    }
}

/// The marks' colours: the app's ink tokens, the same in light and dark.
public struct BoardPalette: Sendable, Hashable {
    public var live: CGColor
    public var region: CGColor
    public var centre: CGColor
    public var doubt: CGColor

    public init(live: CGColor, region: CGColor, centre: CGColor, doubt: CGColor) {
        self.live = live
        self.region = region
        self.centre = centre
        self.doubt = doubt
    }
}

extension BoardMarks {
    /// Draws the marks into `context`, whose user space is mm from the target centre, y up.
    /// Line widths are in mm: on the whole card a millimetre is about a point and a half.
    func draw(in context: CGContext, palette: BoardPalette) {
        let halo = CGColor(gray: 1, alpha: 0.5)
        func ellipse(_ e: TargetEllipse) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: e.points().map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
            return path
        }
        func stroke(_ path: CGPath, _ colour: CGColor, width: Double, dash: [CGFloat] = [], cap: CGLineCap = .butt) {
            context.addPath(path)
            context.setStrokeColor(colour)
            context.setLineWidth(width)
            context.setLineDash(phase: 0, lengths: dash)
            context.setLineCap(cap)
            context.strokePath()
        }
        if let prediction {
            let path = ellipse(prediction)
            stroke(path, halo, width: 1.6)
            stroke(path, palette.region, width: 0.8, dash: [3.5, 2.5])
        }
        if let region {
            let path = ellipse(region)
            context.addPath(path)
            context.setFillColor(palette.region.copy(alpha: 0.12) ?? palette.region)
            context.fillPath()
            stroke(path, halo, width: 1.6)
            stroke(path, palette.region, width: 0.8)
        }
        if let centre {
            let arm = 5.0
            let cross = CGMutablePath()
            cross.move(to: CGPoint(x: centre.x - arm, y: centre.y))
            cross.addLine(to: CGPoint(x: centre.x + arm, y: centre.y))
            cross.move(to: CGPoint(x: centre.x, y: centre.y - arm))
            cross.addLine(to: CGPoint(x: centre.x, y: centre.y + arm))
            stroke(cross, CGColor(gray: 1, alpha: 1), width: 2.6, cap: .round)
            stroke(cross, palette.centre, width: 1.3, cap: .round)
        }
        for ring in rings {
            let c = CGPoint(x: ring.centre.x, y: ring.centre.y)
            switch ring.style {
            case .doubtful:
                stroke(BoardPrint.circle(ring.gauge, at: c), palette.doubt, width: 0.6, dash: [1.2, 0.8])
            case .live:
                stroke(BoardPrint.circle(ring.gauge + 2, at: c), palette.live, width: 1)
            case .selected:
                stroke(BoardPrint.circle(ring.gauge + 2, at: c), halo, width: 2)
                stroke(BoardPrint.circle(ring.gauge + 2, at: c), palette.region, width: 1.2)
            }
        }
    }
}
