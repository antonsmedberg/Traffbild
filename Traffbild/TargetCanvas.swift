import CoreText
import SwiftUI
import TraffbildCore

/// A hole as the target draws it: the bullet's own diameter, a thin outline of the
/// scoring gauge round it, and a small number (values belong in the score strip).
struct HoleMark: Hashable, Identifiable {
    enum Emphasis: Hashable {
        case none
        /// The shot just fired (range-flag red).
        case live
        case selected
    }

    var id: Int
    var point: Point
    /// Shown beside the hole; nil where there are too many holes to number.
    var number: Int?
    /// Bullet diameter, mm.
    var diameter: Double
    /// Scoring gauge diameter, mm.
    var gauge: Double
    /// To be checked with the gauge: its rim dashed in the accent.
    var checkWithGauge: Bool
    var emphasis = Emphasis.none
}

extension [Shot] {
    /// Marks for these shots, numbered in order, each scored with its own uncertainty.
    func marks(caliber: Double, live: Int? = nil, selected: Int? = nil, numbered: Bool = true) -> [HoleMark] {
        enumerated().map { index, shot in
            HoleMark(id: index, point: shot.point, number: numbered ? index + 1 : nil, diameter: caliber, gauge: gauge(for: caliber),
                     checkWithGauge: shot.scored(caliber: caliber).checkWithGauge,
                     emphasis: index == selected ? .selected : index == live ? .live : .none)
        }
    }
}

/// The group's marks: its centre (red cross), where its true centre lies with 95 %
/// certainty (blue, filled) and where 95 % of the next shots land (blue, dashed).
struct GroupMarks: Hashable {
    var centre: Point
    var region: TargetEllipse?
    var prediction: TargetEllipse?

    init(centre: Point, test: CentreTest?) {
        self.centre = centre
        region = test?.region
        prediction = test?.prediction
    }
}

/// A heat map ready to draw: the density as an image over ±130 mm and its 50, 80 and 95 %
/// contours (the levels that hold that share of the shots), from 10 shots up.
struct HeatOverlay {
    static let half = 130.0
    let image: CGImage
    let contours: [Path]

    init?(shots: [Point]) {
        guard shots.count >= heatMapMinimumShots else { return nil }
        let grid = heatGrid(shots, half: Self.half, cell: 2)
        var pixels = [UInt8](repeating: 0, count: grid.size * grid.size * 4)
        for i in 0..<(grid.size * grid.size) {
            let color = heatColor(grid.max > 0 ? grid.values[i] / grid.max : 0)
            pixels[i * 4] = color.red
            pixels[i * 4 + 1] = color.green
            pixels[i * 4 + 2] = color.blue
            pixels[i * 4 + 3] = color.alpha
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: grid.size, height: grid.size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: grid.size * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        self.image = image
        contours = hitLevels(grid, shots).map { level in
            Path { path in
                for segment in contourSegments(grid, level: level) {
                    path.move(to: CGPoint(x: segment.from.x, y: -segment.from.y))
                    path.addLine(to: CGPoint(x: segment.to.x, y: -segment.to.y))
                }
            }
        }
    }
}

/// Target millimetres (x right, y up) to view points and back.
struct TargetGeometry {
    var size: CGSize
    /// Millimetres shown either side of the centre at zoom 1.
    var half: Double
    var zoom = 1.0
    /// How far the zoomed target is moved, points.
    var pan = CGSize.zero

    /// Points per millimetre.
    var scale: Double { min(size.width, size.height) / (2 * half) * zoom }
    var origin: CGPoint { CGPoint(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height) }

    func point(_ p: Point) -> CGPoint {
        CGPoint(x: origin.x + p.x * scale, y: origin.y - p.y * scale)
    }

    func millimetres(_ q: CGPoint) -> Point {
        Point(x: (q.x - origin.x) / scale, y: -(q.y - origin.y) / scale)
    }
}

/// The printed figures as outlines (Arial, as printed), in mm with y down, each centred on
/// the origin by its ink box and sized so an "8" is 9.7 mm tall.
enum PrintedFigures {
    static let outlines: [Path] = {
        let font = CTFontCreateWithName("ArialMT" as CFString, 100, nil)
        func outline(_ value: Int) -> CGPath {
            let path = CGMutablePath()
            let characters = Array(String(value).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
            if let glyph = glyphs.first, let shape = CTFontCreatePathForGlyph(font, glyph, nil) { path.addPath(shape) }
            return path
        }
        let scale = Target.figureHeight / outline(8).boundingBoxOfPath.height
        return (0...9).map { value in
            let shape = outline(value)
            let box = shape.boundingBoxOfPath
            // Glyphs count y up; the drawing counts y down.
            let place = CGAffineTransform(translationX: -box.midX, y: -box.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: -scale))
            return Path(shape).applying(place)
        }
    }()
}

/// Draws the target from its geometry in SPEC.md, crisp at any zoom: the card, the black,
/// the rings and the figures, then the heat map, the group's marks and the holes.
struct TargetCanvas: View {
    var holes: [HoleMark] = []
    var group: GroupMarks?
    var heat: HeatOverlay?
    var half = 108.0
    var zoom = 1.0
    var pan = CGSize.zero

    var body: some View {
        Canvas { context, size in
            let geometry = TargetGeometry(size: size, half: half, zoom: zoom, pan: pan)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Ink.backdrop))
            var mm = context
            mm.translateBy(x: geometry.origin.x, y: geometry.origin.y)
            mm.scaleBy(x: geometry.scale, y: geometry.scale)
            TargetPrint.draw(in: &mm)
            if let heat {
                mm.draw(Image(decorative: heat.image, scale: 1).interpolation(.high),
                        in: CGRect(x: -HeatOverlay.half, y: -HeatOverlay.half, width: 2 * HeatOverlay.half, height: 2 * HeatOverlay.half))
                for (path, width) in zip(heat.contours, [1.4, 1.1, 0.8]) {
                    mm.stroke(path, with: .color(.white.opacity(0.9)), lineWidth: width / geometry.scale)
                }
            }
            if let group { GroupPainter.draw(group, in: &mm, scale: geometry.scale) }
            HolePainter.draw(holes, in: &mm, scale: geometry.scale)
            HolePainter.label(holes, in: &context, geometry: geometry)
        }
    }
}

/// The print: the card, the black, its card-coloured lines, the ink rings and the figures.
enum TargetPrint {
    static let cardWidth = 252.0
    static let cardHeight = 259.0

    static func draw(in mm: inout GraphicsContext) {
        let card = Path(CGRect(x: -cardWidth / 2, y: -cardHeight / 2, width: cardWidth, height: cardHeight))
        mm.fill(card, with: .color(Ink.card))
        mm.clip(to: card)
        mm.fill(circle(Target.blackRadius), with: .color(Ink.print))
        // ISSF measures a ring to the outside of its line, so each line lies just inside its radius.
        for radius in [ringRadius(8), ringRadius(9), ringRadius(10), Target.innerTen] {
            mm.stroke(circle(radius - Target.whiteLine / 2), with: .color(Ink.card), lineWidth: Target.whiteLine)
        }
        let reach = hypot(cardWidth, cardHeight) / 2
        for value in 1...6 where ringRadius(value) < reach {
            mm.stroke(circle(ringRadius(value) - Target.inkLine / 2), with: .color(Ink.print), lineWidth: Target.inkLine)
        }
        for value in 1...9 {
            let r = (ringRadius(value) + ringRadius(value + 1)) / 2
            var places: [CGPoint] = []
            if r + 6 <= cardHeight / 2 { places += [CGPoint(x: 0, y: -r), CGPoint(x: 0, y: r)] }
            if r + 4.5 <= cardWidth / 2 { places += [CGPoint(x: r, y: 0), CGPoint(x: -r, y: 0)] }
            for place in places {
                mm.fill(PrintedFigures.outlines[value].offsetBy(dx: place.x, dy: place.y), with: .color(value >= 7 ? Ink.card : Ink.print))
            }
        }
    }

    static func circle(_ radius: Double, at centre: CGPoint = .zero) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius))
    }
}

enum GroupPainter {
    static func ellipse(_ e: TargetEllipse) -> Path {
        Path { path in
            let points = e.points().map { CGPoint(x: $0.x, y: -$0.y) }
            path.addLines(points)
            path.closeSubpath()
        }
    }

    static func draw(_ group: GroupMarks, in mm: inout GraphicsContext, scale: Double) {
        let point = 1 / scale
        if let prediction = group.prediction {
            let path = ellipse(prediction)
            mm.stroke(path, with: .color(.white.opacity(0.5)), lineWidth: 2.4 * point)
            mm.stroke(path, with: .color(Ink.region), style: StrokeStyle(lineWidth: 1.2 * point, dash: [5 * point, 3.5 * point]))
        }
        if let region = group.region {
            let path = ellipse(region)
            mm.fill(path, with: .color(Ink.region.opacity(0.12)))
            mm.stroke(path, with: .color(.white.opacity(0.5)), lineWidth: 2.4 * point)
            mm.stroke(path, with: .color(Ink.region), lineWidth: 1.2 * point)
        }
        let arm = 7 * point
        let c = CGPoint(x: group.centre.x, y: -group.centre.y)
        let cross = Path { path in
            path.move(to: CGPoint(x: c.x - arm, y: c.y))
            path.addLine(to: CGPoint(x: c.x + arm, y: c.y))
            path.move(to: CGPoint(x: c.x, y: c.y - arm))
            path.addLine(to: CGPoint(x: c.x, y: c.y + arm))
        }
        mm.stroke(cross, with: .color(.white), style: StrokeStyle(lineWidth: 4 * point, lineCap: .round))
        mm.stroke(cross, with: .color(Ink.centre), style: StrokeStyle(lineWidth: 2 * point, lineCap: .round))
    }
}

enum HolePainter {
    /// Holes at the bullet's diameter with the gauge's outline round them.
    static func draw(_ holes: [HoleMark], in mm: inout GraphicsContext, scale: Double) {
        let point = 1 / scale
        for hole in holes {
            let c = CGPoint(x: hole.point.x, y: -hole.point.y)
            mm.fill(TargetPrint.circle(hole.diameter / 2, at: c), with: .color(Ink.hole.opacity(0.92)))
            let rim = TargetPrint.circle(hole.gauge / 2, at: c)
            if hole.checkWithGauge {
                mm.stroke(rim, with: .color(Palette.accent), style: StrokeStyle(lineWidth: max(0.7, 1.4 * point), dash: [1.2, 0.8]))
            } else {
                mm.stroke(rim, with: .color(Ink.holeEdge), lineWidth: max(0.45, 1 * point))
            }
            switch hole.emphasis {
            case .none: break
            case .live: mm.stroke(TargetPrint.circle(hole.gauge / 2 + 2, at: c), with: .color(Palette.accent), lineWidth: 1.6 * point)
            case .selected: mm.stroke(TargetPrint.circle(hole.gauge / 2 + 2, at: c), with: .color(Ink.region), lineWidth: 2 * point)
            }
        }
    }

    /// Each hole's number on a small dark tab, in points so it reads at any zoom.
    static func label(_ holes: [HoleMark], in context: inout GraphicsContext, geometry: TargetGeometry) {
        for hole in holes {
            guard let number = hole.number else { continue }
            let text = context.resolve(Text(verbatim: "\(number)").font(.caption2.weight(.bold)).foregroundStyle(.white))
            let size = text.measure(in: CGSize(width: 200, height: 100))
            let c = geometry.point(hole.point)
            let r = hole.gauge / 2 * geometry.scale
            let box = CGRect(x: c.x + r * 0.75 + 1, y: c.y - r * 0.75 - size.height - 1, width: size.width + 6, height: size.height + 2)
            context.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(Ink.holeEdge.opacity(0.82)))
            context.draw(text, in: box.insetBy(dx: 3, dy: 1))
        }
    }
}

#Preview("Target with a series") {
    let shots = [Shot(x: -20.1, y: 18.56, sd: 0.39), Shot(x: 0.33, y: 16.17, sd: 0.44), Shot(x: -60.26, y: -16.48, sd: 0.43),
                 Shot(x: -61.75, y: -26.12, sd: 0.37), Shot(x: -100.72, y: 23.38, sd: 0.38)]
    let points = shots.map(\.point)
    TargetCanvas(holes: shots.marks(caliber: 5.6, live: 4),
                 group: GroupMarks(centre: Point(x: -48.5, y: 3.1), test: centreTest(points)))
        .aspectRatio(1, contentMode: .fit)
        .padding()
}

#Preview("Heat map, zoomed") {
    var random = SeededRandom(seed: 4)
    let shots = (0..<30).map { _ in simulateShot(ShooterModel(sigma: 22, bias: Point(x: 8, y: -5)), &random) }
    TargetCanvas(holes: shots.map { Shot($0) }.marks(caliber: 9), heat: HeatOverlay(shots: shots), zoom: 1.8)
        .aspectRatio(1, contentMode: .fit)
        .padding()
}
