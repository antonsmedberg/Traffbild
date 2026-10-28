// The card's textures, drawn on the CPU with Core Graphics in millimetres (x right, y up,
// from the target centre): the tiled paper, the print, and each hole stamped from the
// atlas the way the manifest says (marks source-over, the opening destination-out, the
// torn fibre's normals source-over on the paper's).

import CoreGraphics
import TraffbildCore

/// A hole on the board: its centre, its bullet's diameter and which torn shape it has.
public struct BoardHole: Sendable, Hashable {
    public var centre: Point
    /// Bullet diameter, mm.
    public var caliber: Double
    /// Which of the atlas's torn shapes, 0 ..< `BoardAssets.variants`.
    public var variant: Int

    public init(centre: Point, caliber: Double, variant: Int) {
        self.centre = centre
        self.caliber = caliber
        self.variant = variant
    }
}

/// The card's colour (alpha 0 in every opening, so the backer shows through), normal and
/// roughness textures. Paper and print are drawn once; each `draw` starts from them and
/// stamps the holes. Not thread-safe: one owner draws at a time.
final class CardTextures {
    struct Images: Sendable {
        var colour: CGImage
        var normal: CGImage
    }

    let roughness: CGImage
    private let assets: BoardAssets
    private let colour: CGContext
    private let normal: CGContext
    private let colourBase: CGImage
    private let normalBase: CGImage

    /// Colour at 12 px/mm (the plan's 12-16, kept low because it is redrawn on every change),
    /// normals at 8 and roughness, which never changes, at 4.
    init(assets: BoardAssets, colourPixelsPerMM: Double = 12, normalPixelsPerMM: Double = 8, roughnessPixelsPerMM: Double = 4) throws {
        self.assets = assets
        let figures = BoardPrint.figures()
        let ink = BoardPrint.ink(figures: figures)
        let paperInBlack = BoardPrint.paperInBlack(figures: figures)
        let tile = CGRect(x: 0, y: 0, width: assets.paperTile, height: assets.paperTile)

        colour = try Self.context(pixelsPerMM: colourPixelsPerMM, space: CGColorSpace(name: CGColorSpace.sRGB)!, alpha: .premultipliedLast)
        let calm = try Self.calmed(assets.paperAlbedo, toward: assets.paperColour)
        Self.paint(colour, ink: ink, paperInBlack: paperInBlack,
                   paper: { $0.draw(calm, in: tile, byTiling: true) },
                   inkFill: CGColor(srgbRed: 0x1C / 255, green: 0x1B / 255, blue: 0x1B / 255, alpha: 1))
        colourBase = try Self.image(colour)

        normal = try Self.context(pixelsPerMM: normalPixelsPerMM, space: CGColorSpaceCreateDeviceRGB(), alpha: .premultipliedLast)
        normal.saveGState()
        normal.clip(to: BoardPrint.cardRect)
        normal.draw(assets.paperNormal, in: tile, byTiling: true)
        normal.restoreGState()
        normalBase = try Self.image(normal)

        let rough = try Self.context(pixelsPerMM: roughnessPixelsPerMM, space: CGColorSpaceCreateDeviceGray(), alpha: .none)
        // The print's ink is smoother than the paper: 0.55 under it (the Blender print material).
        Self.paint(rough, ink: ink, paperInBlack: paperInBlack,
                   paper: { $0.draw(assets.paperRoughness, in: tile, byTiling: true) },
                   inkFill: CGColor(gray: 0.55, alpha: 1))
        roughness = try Self.image(rough)
    }

    /// The colour and normal textures with these holes.
    func draw(_ holes: [BoardHole]) throws -> Images {
        let card = BoardPrint.cardRect
        let stamps = holes.map { hole in
            let (cell, scale) = assets.cell(caliber: hole.caliber, variant: hole.variant)
            let side = assets.cellSize * scale
            return (cell: cell, rect: CGRect(x: hole.centre.x - side / 2, y: hole.centre.y - side / 2, width: side, height: side))
        }

        colour.saveGState()
        colour.setBlendMode(.copy)
        colour.draw(colourBase, in: card)
        colour.setBlendMode(.normal)
        colour.clip(to: card)
        for stamp in stamps {
            if let marks = assets.holeAlbedo.cropping(to: stamp.cell.rect) { colour.draw(marks, in: stamp.rect) }
        }
        // Every opening after all the marks, so a touching hole's marks never fill an opening.
        colour.setFillColor(CGColor(gray: 0, alpha: 1))
        for stamp in stamps {
            guard let opening = assets.holeOpening.cropping(to: stamp.cell.rect) else { continue }
            colour.saveGState()
            colour.clip(to: stamp.rect, mask: opening)
            colour.setBlendMode(.destinationOut)
            colour.fill(stamp.rect)
            colour.restoreGState()
        }
        colour.restoreGState()

        normal.saveGState()
        normal.setBlendMode(.copy)
        normal.draw(normalBase, in: card)
        normal.setBlendMode(.normal)
        normal.clip(to: card)
        for stamp in stamps {
            if let fibre = assets.holeNormal.cropping(to: stamp.cell.rect) { normal.draw(fibre, in: stamp.rect) }
        }
        normal.restoreGState()

        return Images(colour: try Self.image(colour), normal: try Self.image(normal))
    }

    /// The paper tile with half its mottle: the sheet's flat colour laid over it at half
    /// opacity, so the card reads closer to the clean print. The normals keep the fibre.
    static func calmed(_ tile: CGImage, toward colour: CGColor) throws -> CGImage {
        guard let context = CGContext(data: nil, width: tile.width, height: tile.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw BoardAssets.LoadError.unreadable("a \(tile.width) x \(tile.height) bitmap") }
        let rect = CGRect(x: 0, y: 0, width: tile.width, height: tile.height)
        context.draw(tile, in: rect)
        context.setFillColor(colour.copy(alpha: 0.5) ?? colour)
        context.fill(rect)
        return try image(context)
    }

    /// A bitmap the card's size, its user space in mm from the target centre, y up.
    static func context(pixelsPerMM: Double, space: CGColorSpace, alpha: CGImageAlphaInfo) throws -> CGContext {
        let width = Int((BoardPrint.cardWidth * pixelsPerMM).rounded())
        let height = Int((BoardPrint.cardHeight * pixelsPerMM).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: alpha.rawValue)
        else { throw BoardAssets.LoadError.unreadable("a \(width) x \(height) bitmap") }
        context.interpolationQuality = .high
        context.translateBy(x: Double(width) / 2, y: Double(height) / 2)
        context.scaleBy(x: pixelsPerMM, y: pixelsPerMM)
        return context
    }

    /// The card: paper, then the ink, then the paper again where the card shows through the black.
    private static func paint(_ context: CGContext, ink: [CGPath], paperInBlack: [CGPath], paper: (CGContext) -> Void, inkFill: CGColor) {
        context.saveGState()
        context.clip(to: BoardPrint.cardRect)
        paper(context)
        context.setFillColor(inkFill)
        for path in ink {
            context.addPath(path)
            context.fillPath()
        }
        paperInBlack.forEach(context.addPath)
        context.clip()
        paper(context)
        context.restoreGState()
    }

    static func image(_ context: CGContext) throws -> CGImage {
        guard let image = context.makeImage() else { throw BoardAssets.LoadError.unreadable("the drawn card") }
        return image
    }
}
