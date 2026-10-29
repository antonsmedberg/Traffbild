// RGBA8 pixels and the Core Image plumbing the photo pipeline reads them with
// (ported from scripts/photo.swift).

import CoreGraphics
import CoreImage
import Foundation

public struct PhotoError: Error, CustomStringConvertible, Sendable {
    public let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// RGBA8 pixels, premultiplied, sRGB, row 0 at the top.
public struct Bitmap: Sendable {
    public var data: [UInt8]
    public let width: Int
    public let height: Int

    public init(_ image: CGImage, width: Int, height: Int) throws {
        self.width = width
        self.height = height
        data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                .map { context in
                    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                    return true
                } ?? false
        }
        guard drawn else { throw PhotoError("Could not make a \(width) x \(height) bitmap") }
    }

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        data = [UInt8](repeating: 0, count: width * height * 4)
    }

    @inline(__always)
    func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
        let i = (y * width + x) * 4
        return (Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
    }

    @inline(__always)
    func luma(_ x: Int, _ y: Int) -> Double {
        let i = (y * width + x) * 4
        return 0.299 * Double(data[i]) + 0.587 * Double(data[i + 1]) + 0.114 * Double(data[i + 2])
    }

    /// Bilinear luma, or nil off the bitmap.
    func luma(at p: CGPoint) -> Double? {
        let x0 = Int(p.x.rounded(.down))
        let y0 = Int(p.y.rounded(.down))
        guard x0 >= 0, y0 >= 0, x0 + 1 < width, y0 + 1 < height else { return nil }
        let fx = p.x - Double(x0)
        let fy = p.y - Double(y0)
        let top = luma(x0, y0) * (1 - fx) + luma(x0 + 1, y0) * fx
        let bottom = luma(x0, y0 + 1) * (1 - fx) + luma(x0 + 1, y0 + 1) * fx
        return top * (1 - fy) + bottom * fy
    }

    /// The pixels as an image, for showing.
    public func cgImage() -> CGImage? {
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

func render(_ image: CIImage, _ rect: CGRect, with context: CIContext) throws -> Bitmap {
    guard let cg = context.createCGImage(image, from: rect) else { throw PhotoError("Could not render the card") }
    return try Bitmap(cg, width: Int(rect.width), height: Int(rect.height))
}

/// Draws `photo` through `map` (photo pixels, y down, to output pixels, y down) into a
/// `width` x `height` bitmap. Core Image counts y up, so the map runs between two flips. It
/// also puts a pixel's value at the pixel's centre, half a pixel from where `luma(at:)` and
/// the black's ellipse fit put it (at the pixel's index), so the photo is moved half a pixel
/// in and the output half a pixel out: the map then means here what it means everywhere else.
func resample(_ photo: CIImage, _ map: CGAffineTransform, width: Int, height: Int, with context: CIContext) throws -> Bitmap {
    let placed = photo.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: photo.extent.height)
        .concatenating(CGAffineTransform(translationX: -0.5, y: -0.5))
        .concatenating(map)
        .concatenating(CGAffineTransform(translationX: 0.5, y: 0.5))
        .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: Double(height))))
    return try render(placed, CGRect(x: 0, y: 0, width: width, height: height), with: context)
}

/// Solves the square system in `m` (each row ends with its right-hand side).
func solve(_ m: [[Double]]) -> [Double]? {
    var m = m
    let n = m.count
    for col in 0..<n {
        guard let pivot = (col..<n).max(by: { abs(m[$0][col]) < abs(m[$1][col]) }), abs(m[pivot][col]) > 1e-12 else { return nil }
        m.swapAt(col, pivot)
        for row in 0..<n where row != col {
            let factor = m[row][col] / m[col][col]
            for k in col...n { m[row][k] -= factor * m[col][k] }
        }
    }
    return (0..<n).map { m[$0][n] / m[$0][$0] }
}

/// Algebraic (Kasa) circle fit.
func circle(through points: [CGPoint]) -> (center: CGPoint, radius: Double) {
    let n = Double(points.count)
    let mx = points.reduce(0) { $0 + $1.x } / n
    let my = points.reduce(0) { $0 + $1.y } / n
    var suu = 0.0, svv = 0.0, suv = 0.0, suuu = 0.0, svvv = 0.0, suvv = 0.0, svuu = 0.0
    for p in points {
        let u = p.x - mx, v = p.y - my
        suu += u * u
        svv += v * v
        suv += u * v
        suuu += u * u * u
        svvv += v * v * v
        suvv += u * v * v
        svuu += v * u * u
    }
    let a = (suuu + suvv) / 2, b = (svvv + svuu) / 2, det = suu * svv - suv * suv
    let uc = (a * svv - b * suv) / det, vc = (b * suu - a * suv) / det
    return (CGPoint(x: uc + mx, y: vc + my), (uc * uc + vc * vc + (suu + svv) / n).squareRoot())
}
