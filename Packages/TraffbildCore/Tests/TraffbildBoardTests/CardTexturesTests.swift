// The card's textures: the print lands where SPEC.md puts it, and every torn hole from the
// atlas is open at its centre and leaves the card whole half a radius outside the bullet.

import CoreGraphics
import Foundation
import Testing
import TraffbildCore
@testable import TraffbildBoard

/// The app's copy of the board assets (Traffbild/Resources/Board), read in place.
let boardDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Traffbild/Resources/Board")
    .standardizedFileURL

/// The board assets for the default card, GESAB.
let boardAssets: BoardAssets = {
    do {
        return try BoardAssets(directory: boardDirectory, sheet: .gesab)
    } catch {
        fatalError("Could not read the board assets: \(error)")
    }
}()

/// The board assets for any card.
func assets(for sheet: BoardSheet) throws -> BoardAssets {
    sheet == .gesab ? boardAssets : try BoardAssets(directory: boardDirectory, sheet: sheet)
}

/// An image's pixels as premultiplied RGBA, read at a point in mm from the target centre (y up),
/// for an image drawn over `region`.
struct Pixels {
    let width: Int
    let height: Int
    let region: CGRect
    private let bytes: [UInt8]

    init(_ image: CGImage, region: CGRect = BoardPrint.cardRect) {
        let (w, h) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let space = image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpaceCreateDeviceRGB()
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.setBlendMode(.copy)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        width = w
        height = h
        self.region = region
        self.bytes = bytes
    }

    /// Red, green, blue and alpha, 0-255, of the pixel under `point`.
    subscript(_ point: Point) -> [UInt8] {
        self[column: Int((point.x - region.minX) * Double(width) / region.width), row: Int((region.maxY - point.y) * Double(height) / region.height)]
    }

    subscript(column column: Int, row row: Int) -> [UInt8] {
        let offset = (row * width + column) * 4
        return Array(bytes[offset ..< offset + 4])
    }
}

extension CardTextures {
    /// The whole card's colour and normals at 12 and 8 px/mm.
    func card(_ holes: [BoardHole]) throws -> Images {
        try draw(holes, over: BoardPrint.cardRect, colourPixelsPerMM: 12, normalPixelsPerMM: 8)
    }
}

@Suite("The card's textures")
struct CardTexturesTests {
    @Test("the black is ink, the card shows through its lines, and the paper is the card's own colour", arguments: BoardSheet.allCases)
    func printLands(sheet: BoardSheet) throws {
        let assets = try assets(for: sheet)
        let textures = try CardTextures(assets: assets)
        let colour = Pixels(try textures.draw([], over: sheet.rect, colourPixelsPerMM: 12, normalPixelsPerMM: 8).colour, region: sheet.rect)
        let black = colour[Point(x: 0, y: 80)]
        let eightLine = colour[Point(x: 0, y: ringRadius(8) - Target.whiteLine / 2)]
        let card = colour[Point(x: 0, y: 115)]
        // The paper averages the colour SPEC gives the card (GESAB #F1E6D2, SPORTEC #EED3A2, ...),
        // and the lines in the black are that paper showing through.
        let paper = try #require(assets.paperColour.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components)
        #expect(black.prefix(3).allSatisfy { $0 < 40 }, "the black at 80 mm is \(black)")
        #expect((0..<3).allSatisfy { abs(Double(eightLine[$0]) - paper[$0] * 255) < 40 }, "the 8-line is \(eightLine), the paper \(paper)")
        #expect((0..<3).allSatisfy { abs(Double(card[$0]) - paper[$0] * 255) < 24 }, "the \(sheet.name) card is \(card), its paper \(paper)")
        #expect([black, eightLine, card].allSatisfy { $0[3] == 255 })
    }

    @Test("the print stops at each card's cut corners, and beyond them the card is see-through", arguments: BoardSheet.allCases)
    func cutCorners(sheet: BoardSheet) throws {
        let colour = Pixels(try CardTextures(assets: try assets(for: sheet)).draw([], over: sheet.rect, colourPixelsPerMM: 12, normalPixelsPerMM: 8).colour,
                            region: sheet.rect)
        // Along each corner's diagonal, inward from the corner: the cut lies chamfer / sqrt 2 in,
        // and SPORTEC's tab stands 7.5 mm out of it toward the corner.
        let cut = sheet.chamfer / 2.0.squareRoot()
        for (sx, sy) in [(1.0, 1.0), (-1.0, 1.0), (-1.0, -1.0), (1.0, -1.0)] {
            func alpha(_ inward: Double) -> UInt8 {
                let d = inward / 2.0.squareRoot()
                return colour[Point(x: sx * (sheet.size.width / 2 - d), y: sy * (sheet.size.height / 2 - d))][3]
            }
            #expect(alpha(cut + 3) == 255, "\(sheet.name): the card is not whole just inside the cut")
            if sheet.chamfer > 0 {
                #expect(alpha(cut - 10) == 0, "\(sheet.name): the card shows 10 mm out of its cut")
                #expect(alpha(cut - 4) == (sheet.tab > 0 ? 255 : 0), "\(sheet.name): the tab is \(sheet.tab > 0 ? "missing" : "there")")
            }
        }
    }

    @Test("every torn hole is open at its centre and whole at 1.5 radii", arguments: [5.6, 9.0, 7.9])
    func holes(caliber: Double) throws {
        let textures = try CardTextures(assets: boardAssets)
        // One hole of each shape, 40 mm apart in a row across the black and the card.
        let holes = (0..<BoardAssets.variants).map { BoardHole(centre: Point(x: -105 + 30 * Double($0), y: -40), caliber: caliber, variant: $0) }
        let images = try textures.card(holes)
        Attachment.record(images.colour, named: "card-colour-\(caliber)", as: .png)
        Attachment.record(images.normal, named: "card-normal-\(caliber)", as: .png)
        let colour = Pixels(images.colour)
        let r = caliber / 2
        for hole in holes {
            #expect(colour[hole.centre][3] == 0, "variant \(hole.variant) is not open at its centre")
            for k in 0..<16 {
                let angle = Double(k) * .pi / 8
                let rim = Point(x: hole.centre.x + 1.5 * r * cos(angle), y: hole.centre.y + 1.5 * r * sin(angle))
                #expect(colour[rim][3] == 255, "variant \(hole.variant) is open at 1.5 r, \(Int(angle * 180 / .pi)) degrees")
            }
            // Not mirrored: the card is whole where y is flipped.
            #expect(colour[Point(x: hole.centre.x, y: -hole.centre.y)][3] == 255)
        }
    }

    @Test("a redraw starts from the clean card: a removed hole leaves no mark")
    func redraw() throws {
        let textures = try CardTextures(assets: boardAssets)
        let clean = Pixels(try textures.card([]).colour)
        let hole = BoardHole(centre: Point(x: 20, y: 30), caliber: 9, variant: 2)
        #expect(Pixels(try textures.card([hole]).colour)[hole.centre][3] == 0)
        let after = Pixels(try textures.card([]).colour)
        for dx in stride(from: -8.0, through: 8, by: 0.5) {
            let p = Point(x: hole.centre.x + dx, y: hole.centre.y + dx / 2)
            #expect(after[p] == clean[p])
        }
    }

    @Test("tiles drawn apart match the whole card where they meet, holes that straddle them included")
    func tilesMeet() throws {
        let textures = try CardTextures(assets: boardAssets)
        let grid = TileGrid(card: BoardPrint.cardRect)
        // Holes across the joins between tiles: on a vertical, a horizontal and a corner.
        let joins = grid.share(5)
        let holes = [BoardHole(centre: Point(x: joins.minX, y: joins.midY), caliber: 9, variant: 1),
                     BoardHole(centre: Point(x: joins.midX + 2, y: joins.maxY - 1), caliber: 5.6, variant: 4),
                     BoardHole(centre: Point(x: joins.maxX, y: joins.minY), caliber: 5.6, variant: 6)]
        let ppm = TileGrid.colourPixelsPerMM
        let whole = Pixels(try textures.draw(holes, over: BoardPrint.cardRect, colourPixelsPerMM: ppm, normalPixelsPerMM: 8).colour)
        var compared = 0, differing = 0, largest = 0
        for index in [0, 1, 4, 5, 6, 9] {
            let region = grid.region(index)
            let tile = Pixels(try textures.draw(holes, over: region, colourPixelsPerMM: ppm, normalPixelsPerMM: 8).colour, region: region)
            #expect(tile.width == grid.pixels(ppm).width && tile.height == grid.pixels(ppm).height)
            // Every pixel of the tile's gutter and the two pixels inside it, against the same pixel of the whole card.
            let edge = Int(TileGrid.gutter * ppm) + 2
            let offset = (column: Int(((region.minX - BoardPrint.cardRect.minX) * ppm).rounded()),
                          row: Int(((BoardPrint.cardRect.maxY - region.maxY) * ppm).rounded()))
            for row in 0..<tile.height {
                for column in 0..<tile.width where row < edge || column < edge || row >= tile.height - edge || column >= tile.width - edge {
                    let (wc, wr) = (column + offset.column, row + offset.row)
                    guard wc >= 0, wr >= 0, wc < whole.width, wr < whole.height else { continue }
                    let a = tile[column: column, row: row], b = whole[column: wc, row: wr]
                    let difference = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
                    largest = max(largest, difference)
                    if difference > 0 { differing += 1 }
                    compared += 1
                }
            }
        }
        // Core Graphics rounds a level or two differently here and there when it composites a
        // region on its own; a seam would differ by far more, and all along the join.
        #expect(compared > 100_000)
        #expect(largest <= 2, "a tile differs from the whole card by \(largest) of 255 where they meet")
        #expect(Double(differing) < 0.005 * Double(compared), "\(differing) of \(compared) pixels differ")
    }
}
