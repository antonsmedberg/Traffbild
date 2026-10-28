// Frames from a recording for the tracker: decoded in order by AVFoundation, a few a
// second kept, each turned into sRGB pixels by Core Image (which reads the video's own
// colour tags) and, when the video is much larger than needed, shrunk by a whole factor.

import AVFoundation
import CoreImage
import Foundation

public enum VideoFrames {
    /// The recording's frames about `perSecond` times a second (the first frame at or after
    /// each step), each at most `longestSide` pixels across, with their time in seconds.
    public static func sample(_ url: URL, perSecond: Double, longestSide: Int = 1920) -> AsyncThrowingStream<(frame: Bitmap, time: Double), Error> {
        AsyncThrowingStream { continuation in
            let reading = Task {
                do {
                    let asset = AVURLAsset(url: url)
                    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw PhotoError("The recording has no video") }
                    let reader = try AVAssetReader(asset: asset)
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                    let provider = reader.outputProvider(for: output)
                    try reader.start()
                    let transform = try await track.load(.preferredTransform)
                    let context = CIContext()
                    var next = 0.0
                    while !Task.isCancelled, let sample = try await provider.next() {
                        let time = sample.presentationTimeStamp.seconds
                        guard time + 1e-6 >= next else { continue }
                        let decoded = try sample.withUnsafeSampleBuffer { buffer -> Bitmap? in
                            guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return nil }
                            return try frame(pixels, transform: transform, longestSide: longestSide, with: context)
                        }
                        guard let decoded else { continue }
                        // The next frame at or after one step on, give or take half a frame.
                        next = time + 1 / perSecond - 0.5 / max(perSecond, 30)
                        continuation.yield((decoded, time))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
    }

    /// One decoded frame as sRGB pixels, upright as the recording's transform says, shrunk by
    /// the smallest whole factor that brings it within `longestSide`.
    static func frame(_ pixels: CVPixelBuffer, transform: CGAffineTransform, longestSide: Int, with context: CIContext) throws -> Bitmap {
        var image = CIImage(cvPixelBuffer: pixels).transformed(by: transform)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let factor = (max(image.extent.width, image.extent.height) / Double(longestSide)).rounded(.up)
        if factor > 1 { image = image.transformed(by: CGAffineTransform(scaleX: 1 / factor, y: 1 / factor)) }
        let width = Int(image.extent.width.rounded(.down)), height = Int(image.extent.height.rounded(.down))
        var bitmap = Bitmap(width: width, height: height)
        bitmap.data.withUnsafeMutableBytes { buffer in
            context.render(image, toBitmap: buffer.baseAddress!, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        return bitmap
    }
}
