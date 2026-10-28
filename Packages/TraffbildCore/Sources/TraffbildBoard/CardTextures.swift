// The card's textures, drawn on the CPU with Core Graphics in millimetres (x right, y up,
// from the target centre), one region of the card at a time: the tiled paper, the print,
// and each hole stamped from the atlas the way the manifest says (marks source-over, the
// opening destination-out, the torn fibre's normals source-over on the paper's).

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

/// Draws any region of the card: its colour (alpha 0 in every opening and off the card, so
/// the backer shows through), its normals and its roughness. Each region is drawn whole from the paper, the
/// print and the holes that reach into it, so regions drawn apart match where they meet.
/// Not thread-safe: one owner draws at a time.
final class CardTextures {
    struct Images: Sendable {
        var colour: CGImage
        var normal: CGImage
    }

    private let assets: BoardAssets
    /// The card's outline: the print stops at it, and outside it the texture is see-through.
    private let outline: CGPath
    /// The paper tile with half its mottle, as `calmed` makes it.
    private let paper: CGImage
    private let ink: [CGPath]
    private let paperInBlack: [CGPath]
    /// The paper tile's square, mm.
    private let tile: CGRect
    /// Bitmaps kept for the next region of the same size: tiles all have one.
    private var bitmaps: [Bitmap: CGContext] = [:]

    private struct Bitmap: Hashable {
        enum Kind: Hashable {
            case colour
            case normal
            case roughness
        }

        var kind: Kind
        var width: Int
        var height: Int
    }

    init(assets: BoardAssets) throws {
        self.assets = assets
        outline = assets.sheet.path
        let figures = BoardPrint.figures()
        ink = BoardPrint.ink(figures: figures)
        paperInBlack = BoardPrint.paperInBlack(figures: figures)
        tile = CGRect(x: 0, y: 0, width: assets.paperTile, height: assets.paperTile)
        paper = try Self.calmed(assets.paperAlbedo, toward: assets.paperColour)
    }

    /// The colour and normals over `region` (mm) with these holes, at these pixels per mm.
    func draw(_ holes: [BoardHole], over region: CGRect, colourPixelsPerMM: Double, normalPixelsPerMM: Double) throws -> Images {
        let stamps = holes.map { assets.stamp(for: $0) }.filter { $0.rect.intersects(region) }

        let colour = try bitmap(.colour, region, colourPixelsPerMM)
        colour.saveGState()
        Self.place(colour, region)
        colour.clear(region)
        colour.addPath(outline)
        colour.clip()
        Self.paint(colour, ink: ink, paperInBlack: paperInBlack, paper: { $0.draw(paper, in: tile, byTiling: true) },
                   inkFill: CGColor(srgbRed: 0x1C / 255, green: 0x1B / 255, blue: 0x1B / 255, alpha: 1))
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

        let normal = try bitmap(.normal, region, normalPixelsPerMM)
        normal.saveGState()
        Self.place(normal, region)
        normal.setBlendMode(.copy)
        normal.draw(assets.paperNormal, in: tile, byTiling: true)
        normal.setBlendMode(.normal)
        for stamp in stamps {
            if let fibre = assets.holeNormal.cropping(to: stamp.cell.rect) { normal.draw(fibre, in: stamp.rect) }
        }
        normal.restoreGState()

        return Images(colour: try Self.image(colour), normal: try Self.image(normal))
    }

    /// The roughness over `region`, which no hole changes: the paper's, and 0.55 under the
    /// print's ink, which is smoother (the Blender print material).
    func roughness(over region: CGRect, pixelsPerMM: Double) throws -> CGImage {
        let rough = try bitmap(.roughness, region, pixelsPerMM)
        rough.saveGState()
        Self.place(rough, region)
        Self.paint(rough, ink: ink, paperInBlack: paperInBlack, paper: { $0.draw(assets.paperRoughness, in: tile, byTiling: true) },
                   inkFill: CGColor(gray: 0.55, alpha: 1))
        rough.restoreGState()
        return try Self.image(rough)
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

    /// A bitmap for `region` at `pixelsPerMM`, kept for the next region of its size.
    private func bitmap(_ kind: Bitmap.Kind, _ region: CGRect, _ pixelsPerMM: Double) throws -> CGContext {
        let key = Bitmap(kind: kind, width: Int((region.width * pixelsPerMM).rounded()), height: Int((region.height * pixelsPerMM).rounded()))
        if let kept = bitmaps[key] { return kept }
        let (space, alpha): (CGColorSpace, CGImageAlphaInfo) = switch kind {
        case .colour: (CGColorSpace(name: CGColorSpace.sRGB)!, .premultipliedLast)
        case .normal: (CGColorSpaceCreateDeviceRGB(), .premultipliedLast)
        case .roughness: (CGColorSpaceCreateDeviceGray(), .none)
        }
        guard let context = CGContext(data: nil, width: key.width, height: key.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: alpha.rawValue)
        else { throw BoardAssets.LoadError.unreadable("a \(key.width) x \(key.height) bitmap") }
        context.interpolationQuality = .high
        bitmaps[key] = context
        return context
    }

    /// Sets the context's user space to mm from the target centre, y up, with `region`
    /// filling its pixels.
    private static func place(_ context: CGContext, _ region: CGRect) {
        context.scaleBy(x: Double(context.width) / region.width, y: Double(context.height) / region.height)
        context.translateBy(x: -region.minX, y: -region.minY)
    }

    /// The print: paper, then the ink, then the paper again where the card shows through the black.
    private static func paint(_ context: CGContext, ink: [CGPath], paperInBlack: [CGPath], paper: (CGContext) -> Void, inkFill: CGColor) {
        context.saveGState()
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
