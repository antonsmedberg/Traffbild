// The card as a thing on the board rather than a picture: its cut edge, which shows when
// the card is turned, and the soft shadow it leaves on the hardboard 3 mm behind it.

import CoreGraphics
import RealityKit
import TraffbildCore

extension BoardSheet {
    /// The card's thickness, mm: target card stock.
    static let thickness = 0.5
    /// How soft the card's shadow on the hardboard is, about the gap between them, how far
    /// it falls right and down, away from the light at the top left, and how far round the
    /// card it is drawn, mm.
    static let shadowSoftness = 3.0
    static let shadowOffset = CGVector(dx: 2, dy: -2)
    static let shadowMargin = 14.0

    /// The card's edge all the way round its outline, from its waved face back by
    /// `thickness`, metres, facing out; long sides in 4 mm steps so the edge follows the wave.
    @MainActor
    func edge(thickness: Double, height: (Point) -> Double) throws -> MeshResource {
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let points = outline
        for (a, b) in zip(points, points.dropFirst() + points.prefix(1)) {
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 1e-9 else { continue }
            // Going round counter-clockwise, the outside is to the right.
            let out = SIMD3(Float((b.y - a.y) / length), Float(-(b.x - a.x) / length), 0)
            let pieces = max(1, Int((length / 4).rounded(.up)))
            for k in 0..<pieces {
                let p = Point(x: a.x + (b.x - a.x) * Double(k) / Double(pieces), y: a.y + (b.y - a.y) * Double(k) / Double(pieces))
                let q = Point(x: a.x + (b.x - a.x) * Double(k + 1) / Double(pieces), y: a.y + (b.y - a.y) * Double(k + 1) / Double(pieces))
                let base = UInt32(positions.count)
                for (point, depth) in [(p, 0.0), (q, 0.0), (q, thickness), (p, thickness)] {
                    positions.append(SIMD3(Float(point.x / 1000), Float(point.y / 1000), Float((height(point) - depth) / 1000)))
                    normals.append(out)
                }
                // Face top p, top q, back q, back p: counter-clockwise seen from outside.
                indices += [base, base + 3, base + 2, base, base + 2, base + 1]
            }
        }
        var descriptor = MeshDescriptor(name: "edge")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates([SIMD2<Float>](repeating: .zero, count: positions.count))
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }

    /// The card's soft shadow on the board, as alpha over black: its outline moved by
    /// `offset` and filled at `strength`, blurred by about `softness` mm (three box blurs,
    /// close to a Gaussian), over the card's rectangle and `margin` mm round it.
    func shadow(strength: Double, softness: Double, offset: CGVector, margin: Double, pixelsPerMM: Double) throws -> CGImage {
        let rect = self.rect.insetBy(dx: -margin, dy: -margin)
        let (width, height) = (Int((rect.width * pixelsPerMM).rounded()), Int((rect.height * pixelsPerMM).rounded()))
        var coverage = [UInt8](repeating: 0, count: width * height)
        let filled = coverage.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.scaleBy(x: Double(width) / rect.width, y: Double(height) / rect.height)
            context.translateBy(x: offset.dx - rect.minX, y: offset.dy - rect.minY)
            context.addPath(path)
            context.setFillColor(gray: 1, alpha: 1)
            context.fillPath()
            return true
        }
        guard filled else { throw BoardAssets.LoadError.unreadable("the card's shadow") }
        // Three passes of a box 2r + 1 wide spread a point like a Gaussian of sigma sqrt(r (r + 1)).
        let sigma = softness * pixelsPerMM
        let r = max(1, Int(((sigma * sigma + 0.25).squareRoot() - 0.5).rounded()))
        var values = coverage.map { Float($0) / 255 }
        for _ in 0..<3 {
            values = Self.boxBlur(values, width: width, height: height, radius: r, across: true)
            values = Self.boxBlur(values, width: width, height: height, radius: r, across: false)
        }
        // Black, premultiplied: only alpha carries the shadow.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4 + 3] = UInt8((min(1, max(0, values[i])) * Float(strength) * 255).rounded())
        }
        let image = pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        guard let image else { throw BoardAssets.LoadError.unreadable("the card's shadow") }
        return image
    }

    /// A running mean over 2 `radius` + 1 pixels along rows (`across`) or columns, edges held.
    private static func boxBlur(_ values: [Float], width: Int, height: Int, radius: Int, across: Bool) -> [Float] {
        var out = [Float](repeating: 0, count: values.count)
        let (lines, length) = across ? (height, width) : (width, height)
        let scale = 1 / Float(2 * radius + 1)
        for line in 0..<lines {
            func at(_ k: Int) -> Float {
                let c = min(length - 1, max(0, k))
                return across ? values[line * width + c] : values[c * width + line]
            }
            var sum = (-radius...radius).reduce(Float(0)) { $0 + at($1) }
            for k in 0..<length {
                out[across ? line * width + k : k * width + line] = sum * scale
                sum += at(k + radius + 1) - at(k - radius)
            }
        }
        return out
    }
}
