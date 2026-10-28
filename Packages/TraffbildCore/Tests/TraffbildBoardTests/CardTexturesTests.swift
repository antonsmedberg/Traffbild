// The card's textures: the print lands where SPEC.md puts it, and every torn hole from the
// atlas is open at its centre and leaves the card whole half a radius outside the bullet.

import CoreGraphics
import Foundation
import Testing
import TraffbildCore
@testable import TraffbildBoard

/// The app's copy of the board assets (Traffbild/Resources/Board), read in place.
let boardAssets: BoardAssets = {
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
    do {
        return try BoardAssets(directory: repository.appendingPathComponent("Traffbild/Resources/Board"))
    } catch {
        fatalError("Could not read the board assets: \(error)")
    }
}()

/// An image's pixels as premultiplied RGBA, read at a point in mm from the target centre (y up).
struct Pixels {
    let width: Int
    let height: Int
    let pixelsPerMM: Double
    private let bytes: [UInt8]

    init(_ image: CGImage, pixelsPerMM: Double) {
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
        self.pixelsPerMM = pixelsPerMM
        self.bytes = bytes
    }

    /// Red, green, blue and alpha, 0-255, of the pixel under `point`.
    subscript(_ point: Point) -> [UInt8] {
        let column = Int((point.x + BoardPrint.cardWidth / 2) * pixelsPerMM)
        let row = Int((BoardPrint.cardHeight / 2 - point.y) * pixelsPerMM)
        let offset = (row * width + column) * 4
        return Array(bytes[offset ..< offset + 4])
    }
}

@Suite("The card's textures")
struct CardTexturesTests {
    @Test("the black is ink, the card shows through its lines, and the paper is the buff card")
    func printLands() throws {
        let textures = try CardTextures(assets: boardAssets)
        let colour = Pixels(try textures.draw([]).colour, pixelsPerMM: 12)
        let black = colour[Point(x: 0, y: 80)]
        let eightLine = colour[Point(x: 0, y: ringRadius(8) - Target.whiteLine / 2)]
        let card = colour[Point(x: 0, y: 115)]
        #expect(black.prefix(3).allSatisfy { $0 < 40 }, "the black at 80 mm is \(black)")
        #expect(eightLine.prefix(3).allSatisfy { $0 > 150 }, "the 8-line is \(eightLine)")
        // The SPORTEC paper averages #EED3A2.
        #expect(abs(Int(card[0]) - 0xEE) < 24 && abs(Int(card[1]) - 0xD3) < 24 && abs(Int(card[2]) - 0xA2) < 24, "the card is \(card)")
        #expect([black, eightLine, card].allSatisfy { $0[3] == 255 })
    }

    @Test("every torn hole is open at its centre and whole at 1.5 radii", arguments: [5.6, 9.0, 7.9])
    func holes(caliber: Double) throws {
        let textures = try CardTextures(assets: boardAssets)
        // One hole of each shape, 40 mm apart in a row across the black and the card.
        let holes = (0..<BoardAssets.variants).map { BoardHole(centre: Point(x: -105 + 30 * Double($0), y: -40), caliber: caliber, variant: $0) }
        let images = try textures.draw(holes)
        Attachment.record(images.colour, named: "card-colour-\(caliber)", as: .png)
        Attachment.record(images.normal, named: "card-normal-\(caliber)", as: .png)
        let colour = Pixels(images.colour, pixelsPerMM: 12)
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
        let clean = Pixels(try textures.draw([]).colour, pixelsPerMM: 12)
        let hole = BoardHole(centre: Point(x: 20, y: 30), caliber: 9, variant: 2)
        #expect(Pixels(try textures.draw([hole]).colour, pixelsPerMM: 12)[hole.centre][3] == 0)
        let after = Pixels(try textures.draw([]).colour, pixelsPerMM: 12)
        for dx in stride(from: -8.0, through: 8, by: 0.5) {
            let p = Point(x: hole.centre.x + dx, y: hole.centre.y + dx / 2)
            #expect(after[p] == clean[p])
        }
    }
}
