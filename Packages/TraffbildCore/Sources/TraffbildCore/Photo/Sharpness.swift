// How sharp a picture of the card is: the blur of the black's edge, where the ink meets the card.

import CoreGraphics
import Foundation

/// The black's edge in `photo` as a blur, mm: the sd of the Gaussian that would blur a sharp
/// edge as much. Along rays across the edge the luma rises from 10 % to 90 % of the way from
/// ink to card over 2.563 sd; the blur is the median over the rays that cross cleanly (ink
/// inside, card outside), each counted at its own pixels per mm. Nil when too few do.
public func edgeBlur(in photo: Bitmap, ellipse: PixelEllipse) -> Double? {
    let (ink, card) = levels(photo, around: ellipse.center, radius: (ellipse.a * ellipse.b).squareRoot())
    guard card - ink > 20 else { return nil }
    let low = ink + 0.1 * (card - ink), high = ink + 0.9 * (card - ink)
    let step = 0.25
    var blurs: [Double] = []
    for k in 0..<72 {
        let t = (Double(k) + 0.5) / 72 * 2 * .pi
        let edge = ellipse.radius(toward: t)
        let pixelsPerMM = edge / Target.blackRadius
        // 6 mm either side: clear of the figures 7 and 6, wide enough for a 2 mm blur.
        let from = edge - 6 * pixelsPerMM
        let count = Int(12 * pixelsPerMM / step)
        var samples: [Double] = []
        for i in 0...count {
            let r = from + Double(i) * step
            guard let l = photo.luma(at: CGPoint(x: ellipse.center.x + r * cos(t), y: ellipse.center.y + r * sin(t))) else { break }
            samples.append(l)
        }
        guard samples.count == count + 1, samples[0] < low, samples[count] > high,
              let top = samples.firstIndex(where: { $0 >= high }), top > 0,
              let bottom = samples[..<top].lastIndex(where: { $0 < low })
        else { continue }
        func crossing(_ level: Double, after i: Int) -> Double {
            Double(i) + (level - samples[i]) / (samples[i + 1] - samples[i])
        }
        let rise = (crossing(high, after: top - 1) - crossing(low, after: bottom)) * step
        blurs.append(rise / 2.563 / pixelsPerMM)
    }
    guard blurs.count >= 24 else { return nil }
    return blurs.sorted()[blurs.count / 2]
}
