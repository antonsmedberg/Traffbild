// A target drawn the way a camera sees it, for the photo tests: BoardPrint's print on a
// light card, holes at known places showing the backing board behind the card, then a
// small turn, blur and noise, all from a seed. It is saved as a PNG and read as any photo.

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
@testable import TraffbildCore

struct SyntheticTarget: Sendable, CustomTestStringConvertible {
    /// Hole centres, mm from the target centre, y up.
    var holes: [Point]
    /// Bullet diameter, mm.
    var caliber = 5.6
    /// The card in the photo, mm per pixel: range photos hold 1.5-2.5 pixels per mm.
    var mmPerPixel = 0.5
    var width = 1200
    var height = 1000
    /// Where the target centre sits, pixels from the photo's middle (y down).
    var offset = CGPoint.zero
    /// How far the card is turned, radians, clockwise in the photo.
    var turn = 0.0
    /// How much shorter the card looks up and down than across, as tilting it away makes it.
    var aspect = 1.0
    /// Gaussian blur, sd in pixels.
    var blur = 0.8
    /// Noise on each pixel, sd in 8-bit levels.
    var noise = 3.0
    var seed: UInt32 = 1

    /// The card, near white: the figures in the black are found as bright, grey pixels.
    static let card = CGColor(srgbRed: 0.94, green: 0.93, blue: 0.9, alpha: 1)
    static let ink = CGColor(srgbRed: 0x1C / 255, green: 0x1B / 255, blue: 0x1B / 255, alpha: 1)
    /// The board behind the card, seen round it and through every hole: light enough to
    /// show in the black, dark enough to show on the card.
    static let backing = CGColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1)

    /// The target centre in the photo, pixels (y down).
    var centrePixel: CGPoint { CGPoint(x: Double(width) / 2 + offset.x, y: Double(height) / 2 + offset.y) }

    var testDescription: String {
        "\(holes.count) holes of \(caliber) mm at \(mmPerPixel) mm per pixel, turned \(turn) rad, blur \(blur) px, noise \(noise), seed \(seed)"
    }

    /// The photo's pixels.
    func bitmap(with context: CIContext) throws -> Bitmap {
        let sharp = CIImage(cgImage: try drawn())
        let blurred = sharp.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: sharp.extent)
        var photo = try pixels(of: blurred, with: context)
        guard noise > 0 else { return photo }
        var random = SeededRandom(seed: seed)
        for i in stride(from: 0, to: photo.data.count, by: 4) {
            let grain = noise * random.normal()
            for channel in i..<(i + 3) {
                photo.data[channel] = UInt8(min(255, max(0, (Double(photo.data[channel]) + grain).rounded())))
            }
        }
        return photo
    }

    /// The photo as PNG data.
    func png(with context: CIContext) throws -> Data {
        let photo = try bitmap(with: context)
        let data = NSMutableData()
        guard let image = photo.cgImage(), let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { throw PhotoError("Could not encode the synthetic target") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PhotoError("Could not encode the synthetic target") }
        return data as Data
    }

    /// The card drawn sharp: Core Graphics counts y up as the print does, so the print is
    /// only moved, turned and scaled into place.
    private func drawn() throws -> CGImage {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw PhotoError("Could not make a \(width) x \(height) bitmap") }
        context.setFillColor(Self.backing)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: centrePixel.x, y: Double(height) - centrePixel.y)
        context.rotate(by: -turn)
        context.scaleBy(x: 1 / mmPerPixel, y: aspect / mmPerPixel)
        // The print stops at the card's edge.
        context.clip(to: BoardPrint.cardRect)
        let figures = BoardPrint.figures()
        context.setFillColor(Self.card)
        context.fill(BoardPrint.cardRect)
        context.setFillColor(Self.ink)
        for path in BoardPrint.ink(figures: figures) {
            context.addPath(path)
            context.fillPath()
        }
        context.saveGState()
        BoardPrint.paperInBlack(figures: figures).forEach(context.addPath)
        context.clip()
        context.setFillColor(Self.card)
        context.fill(BoardPrint.cardRect)
        context.restoreGState()
        context.setFillColor(Self.backing)
        for hole in holes {
            let r = caliber / 2
            context.fillEllipse(in: CGRect(x: hole.x - r, y: hole.y - r, width: 2 * r, height: 2 * r))
        }
        guard let image = context.makeImage() else { throw PhotoError("Could not draw the synthetic target") }
        return image
    }
}
