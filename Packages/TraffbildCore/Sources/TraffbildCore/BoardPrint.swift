// The printed target from its geometry in SPEC.md, as paths in millimetres from the centre,
// x right, y up: the same print the app's TargetCanvas draws, for the board's textures and
// the synthetic targets the photo tests read.

import CoreGraphics
import CoreText

/// The print on the card: what the ink covers, and where the card shows through the black
/// (its lines and figures). The card is GESAB-sized, as on the app's drawn target.
public enum BoardPrint {
    public static let cardWidth = 252.0
    public static let cardHeight = 259.0
    public static let cardRect = CGRect(x: -cardWidth / 2, y: -cardHeight / 2, width: cardWidth, height: cardHeight)

    /// The printed figures 0-9 as outlines (Arial, as printed), y up, each centred on the
    /// origin by its ink box and sized so an "8" is 9.7 mm tall.
    public static func figures() -> [CGPath] {
        let font = CTFontCreateWithName("ArialMT" as CFString, 100, nil)
        func outline(_ value: Int) -> CGPath {
            let characters = Array(String(value).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
            return glyphs.first.flatMap { CTFontCreatePathForGlyph(font, $0, nil) } ?? CGMutablePath()
        }
        let scale = Target.figureHeight / outline(8).boundingBoxOfPath.height
        return (0...9).map { value in
            let shape = outline(value)
            let box = shape.boundingBoxOfPath
            var place = CGAffineTransform(translationX: -box.midX, y: -box.midY).concatenating(CGAffineTransform(scaleX: scale, y: scale))
            return shape.copy(using: &place) ?? shape
        }
    }

    /// Each figure printed on the card: its value and where its middle sits, at mid-ring on
    /// the axes wherever it fits on the card.
    static var figurePlaces: [(value: Int, at: CGPoint)] {
        (1...9).flatMap { value in
            let r = (ringRadius(value) + ringRadius(value + 1)) / 2
            var places: [CGPoint] = []
            if r + 6 <= cardHeight / 2 { places += [CGPoint(x: 0, y: r), CGPoint(x: 0, y: -r)] }
            if r + 4.5 <= cardWidth / 2 { places += [CGPoint(x: r, y: 0), CGPoint(x: -r, y: 0)] }
            return places.map { (value, $0) }
        }
    }

    /// What the ink covers: the black, the rings outside it and the figures printed in ink.
    /// ISSF measures a ring to the outside of its line, so each line lies just inside its radius.
    public static func ink(figures: [CGPath]) -> [CGPath] {
        let reach = hypot(cardWidth, cardHeight) / 2
        let rings = (1...6).filter { ringRadius($0) < reach }.map { line(ringRadius($0), width: Target.inkLine) }
        let printed = figurePlaces.filter { $0.value < 7 }.map { placed(figures[$0.value], at: $0.at) }
        return [circle(Target.blackRadius)] + rings + printed
    }

    /// Where the card shows through the black: its lines and the figures printed in card colour.
    public static func paperInBlack(figures: [CGPath]) -> [CGPath] {
        let lines = [ringRadius(8), ringRadius(9), ringRadius(10), Target.innerTen].map { line($0, width: Target.whiteLine) }
        return lines + figurePlaces.filter { $0.value >= 7 }.map { placed(figures[$0.value], at: $0.at) }
    }

    static func circle(_ radius: Double, at centre: CGPoint = .zero) -> CGPath {
        CGPath(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius), transform: nil)
    }

    /// A printed ring line whose outer edge is `radius`, as a filled outline.
    static func line(_ radius: Double, width: Double) -> CGPath {
        circle(radius - width / 2).copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
    }

    static func placed(_ figure: CGPath, at point: CGPoint) -> CGPath {
        var move = CGAffineTransform(translationX: point.x, y: point.y)
        return figure.copy(using: &move) ?? figure
    }
}
