// Frames from a recording for the tracker: decoded in order by AVFoundation, a few a
// second kept, each turned into sRGB pixels by Core Image (which reads the video's own
// colour tags) and, when the video is much larger than needed, shrunk by a whole factor.

import AVFoundation
import CoreImage
import Foundation

/// A recording's frames about `perSecond` times a second (the first frame at or after each
/// step), each at most `longestSide` pixels across, with their time in seconds, from `start`
/// on. A frame is decoded only when the next one is asked for, so a long recording never
/// piles up.
public struct VideoFrames: AsyncSequence, Sendable {
    public typealias Element = (frame: Bitmap, time: Double)

    let url: URL
    let perSecond: Double
    let longestSide: Int
    let start: Double

    public init(_ url: URL, perSecond: Double, longestSide: Int = 1920, from start: Double = 0) {
        self.url = url
        self.perSecond = perSecond
        self.longestSide = longestSide
        self.start = start
    }

    /// Where a reading that last took the frame at `time` goes on from: the step it would have
    /// taken next. For going on after the reading was interrupted.
    public func resuming(after time: Double) -> VideoFrames {
        VideoFrames(url, perSecond: perSecond, longestSide: longestSide, from: Self.step(after: time, perSecond: perSecond))
    }

    /// The next frame at or after one step on, give or take half a frame.
    static func step(after time: Double, perSecond: Double) -> Double {
        time + 1 / perSecond - 0.5 / Swift.max(perSecond, 30)
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(frames: self)
    }

    public struct Iterator: AsyncIteratorProtocol {
        let frames: VideoFrames
        private var reading: (reader: AVAssetReader, provider: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>,
                              transform: CGAffineTransform)?
        private let context = CIContext()
        private var next = 0.0

        init(frames: VideoFrames) {
            self.frames = frames
            next = frames.start
        }

        public mutating func next() async throws -> Element? {
            if reading == nil {
                let asset = AVURLAsset(url: frames.url)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw PhotoError("The recording has no video") }
                let reader = try AVAssetReader(asset: asset)
                // From a second early: the reader gives the frame on screen at the range's start
                // that start as its time, and the frames before `next` are passed over anyway.
                if frames.start > 1 {
                    reader.timeRange = CMTimeRange(start: CMTime(seconds: frames.start - 1, preferredTimescale: 600), end: .positiveInfinity)
                }
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                let provider = reader.outputProvider(for: output)
                try reader.start()
                reading = (reader, provider, try await track.load(.preferredTransform))
            }
            guard let reading else { return nil }
            while !Task.isCancelled, let sample = try await reading.provider.next() {
                let time = sample.presentationTimeStamp.seconds
                guard time + 1e-6 >= next else { continue }
                let (transform, longestSide, context) = (reading.transform, frames.longestSide, context)
                let decoded = try sample.withUnsafeSampleBuffer { buffer -> Bitmap? in
                    guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return nil }
                    return try VideoFrames.bitmap(pixels, transform: transform, longestSide: longestSide, with: context)
                }
                guard let decoded else { continue }
                next = VideoFrames.step(after: time, perSecond: frames.perSecond)
                return (decoded, time)
            }
            return nil
        }
    }

    /// One decoded frame as sRGB pixels, upright as `transform` (the recording's own) says,
    /// shrunk by the smallest whole factor that brings it within `longestSide`. For a
    /// recording's frames and the camera's.
    public static func bitmap(_ pixels: CVPixelBuffer, transform: CGAffineTransform = .identity, longestSide: Int, with context: CIContext) throws -> Bitmap {
        var image = CIImage(cvPixelBuffer: pixels).transformed(by: transform)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let factor = (Swift.max(image.extent.width, image.extent.height) / Double(longestSide)).rounded(.up)
        if factor > 1 { image = image.transformed(by: CGAffineTransform(scaleX: 1 / factor, y: 1 / factor)) }
        let width = Int(image.extent.width.rounded(.down)), height = Int(image.extent.height.rounded(.down))
        guard width > 0, height > 0 else { throw PhotoError("An empty frame") }
        var bitmap = Bitmap(width: width, height: height)
        bitmap.data.withUnsafeMutableBytes { buffer in
            context.render(image, toBitmap: buffer.baseAddress!, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        return bitmap
    }
}
