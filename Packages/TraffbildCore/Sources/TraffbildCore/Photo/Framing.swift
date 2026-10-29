// Whether a camera frame shows the card well enough to take a photo of it.

import CoreGraphics
import Foundation

/// The black in a camera frame and whether the frame is ready for a photo: the black's centre
/// within 10 % of the frame's centre, its outline nearly round (seen square-on), its
/// diameter at least 40 % of the frame's short side, and its edge sharp.
public struct Framing: Sendable, Hashable {
    /// The blurriest edge still sharp, in the frame's pixels: a frame in focus reads about one
    /// pixel however near the card is, so it is counted in pixels, not mm.
    public static let sharpBlurPixels = 1.5

    /// The black's outline, in the frame's pixels (y down).
    public var ellipse: PixelEllipse
    /// The black's edge as a blur, mm; nil when it could not be read.
    public var blur: Double?
    public var centred: Bool
    public var squareOn: Bool
    public var bigEnough: Bool
    public var sharp: Bool

    public var ready: Bool { centred && squareOn && bigEnough && sharp }
}

/// How `frame` shows the card, or nil when it shows no black disk.
public func framing(of frame: Bitmap) -> Framing? {
    // A frame without a disk, or whose edge can't be fitted, has nothing to frame yet.
    guard let hint = findBlackDisk(in: frame), let found = try? blackEllipse(in: frame, hint: hint) else { return nil }
    let e = found.ellipse
    let (width, height) = (Double(frame.width), Double(frame.height))
    let blur = edgeBlur(in: frame, ellipse: e)
    let pixelsPerMM = (e.a * e.b).squareRoot() / Target.blackRadius
    return Framing(ellipse: e, blur: blur,
                   centred: abs(e.center.x - width / 2) <= 0.1 * width && abs(e.center.y - height / 2) <= 0.1 * height,
                   squareOn: min(e.a, e.b) / max(e.a, e.b) >= 0.93,
                   bigEnough: 2 * (e.a * e.b).squareRoot() >= 0.4 * min(width, height),
                   sharp: blur.map { $0 * pixelsPerMM <= Framing.sharpBlurPixels } ?? false)
}
