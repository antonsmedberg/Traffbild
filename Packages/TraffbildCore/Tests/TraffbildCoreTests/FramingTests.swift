// The camera's framing check on drawn frames the size the camera sends (960 x 1280, upright):
// the black's edge blur against the blur it was drawn with, and each condition for a photo.

import CoreImage
import Foundation
import Testing
@testable import TraffbildCore

@Suite("Framing a photo")
struct FramingTests {
    /// A camera frame of the card with no holes.
    private func frame(mmPerPixel: Double = 0.4, offset: CGPoint = .zero, aspect: Double = 1, blur: Double = 0.8) throws -> Bitmap {
        try SyntheticTarget(holes: [], mmPerPixel: mmPerPixel, width: 960, height: 1280, offset: offset, aspect: aspect, blur: blur, noise: 2)
            .bitmap(with: CIContext())
    }

    @Test("the black's edge blur reads back the blur it was drawn with", arguments: [1.0, 2.0, 4.0])
    func edgeBlurReadsBack(pixels: Double) throws {
        let mmPerPixel = 0.5
        let card = try frame(mmPerPixel: mmPerPixel, blur: pixels)
        let found = try blackEllipse(in: card, hint: try #require(findBlackDisk(in: card)))
        let blur = try #require(edgeBlur(in: card, ellipse: found.ellipse))
        let drawn = pixels * mmPerPixel
        #expect(abs(blur - drawn) <= 0.1 + 0.1 * drawn, "drawn with \(drawn) mm, read as \(blur) mm")
    }

    @Test("a centred, square-on, near and sharp card is ready for a photo")
    func ready() throws {
        let framing = try #require(framing(of: try frame()))
        #expect(framing.centred && framing.squareOn && framing.bigEnough && framing.sharp)
        #expect(framing.ready)
    }

    @Test("off centre, seen at a slant, too far away or blurred, it is not, and says which")
    func notReady() throws {
        let aside = try #require(framing(of: try frame(offset: CGPoint(x: 140, y: 0))))
        #expect(!aside.centred && aside.squareOn && aside.bigEnough && aside.sharp && !aside.ready)
        let slanted = try #require(framing(of: try frame(aspect: 0.88)))
        #expect(slanted.centred && !slanted.squareOn && slanted.bigEnough && slanted.sharp && !slanted.ready)
        let far = try #require(framing(of: try frame(mmPerPixel: 0.7, blur: 0.5)))
        #expect(far.centred && far.squareOn && !far.bigEnough && far.sharp && !far.ready)
        let blurred = try #require(framing(of: try frame(blur: 4)))
        #expect(blurred.centred && blurred.squareOn && blurred.bigEnough && !blurred.sharp && !blurred.ready)
    }

    @Test("a frame without the card has nothing to frame")
    func noCard() {
        #expect(framing(of: Bitmap(width: 960, height: 1280)) == nil)
    }
}
