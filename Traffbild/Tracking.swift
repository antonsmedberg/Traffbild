import AVFoundation
import CoreImage
import CoreTransferable
import Observation
import Synchronization
import TraffbildCore
import UniformTypeIdentifiers

/// The tracker on its own actor: frames from a recording or the camera arrive while the app
/// goes on, and are taken one at a time, in order.
actor TrackingWorker {
    private var tracker: SequenceTracker

    init(caliber: Double) {
        tracker = SequenceTracker(caliber: caliber)
    }

    func process(_ frame: Bitmap, at time: Double) -> TrackerFrame {
        tracker.process(frame, at: time)
    }
}

/// The camera's frames, handed on from the capture queue: a small picture about fifteen
/// times a second for the preview, and a frame about four times a second for the tracker,
/// each stream keeping only the newest. Times count from the first frame.
final class FrameFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, Sendable {
    struct Frame: Sendable {
        let bitmap: Bitmap
        let time: Double
    }

    private struct Timing {
        var origin: Double?
        var frame = -Double.infinity
        var preview = -Double.infinity
        var paused = false
    }

    let frames: AsyncStream<Frame>
    let previews: AsyncStream<CGImage>
    private let frameInput: AsyncStream<Frame>.Continuation
    private let previewInput: AsyncStream<CGImage>.Continuation
    private let context = CIContext()
    private let timing = Mutex(Timing())

    override init() {
        (frames, frameInput) = AsyncStream.makeStream(of: Frame.self, bufferingPolicy: .bufferingNewest(1))
        (previews, previewInput) = AsyncStream.makeStream(of: CGImage.self, bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    /// While paused the preview goes on and the tracker gets nothing.
    func pause(_ paused: Bool) {
        timing.withLock { $0.paused = paused }
    }

    func finish() {
        frameInput.finish()
        previewInput.finish()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let stamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let (time, takeFrame, takePreview) = timing.withLock { timing -> (Double, Bool, Bool) in
            let origin = timing.origin ?? stamp
            timing.origin = origin
            let time = stamp - origin
            let frame = !timing.paused && time - timing.frame >= 0.25
            let preview = time - timing.preview >= 1.0 / 15
            if frame { timing.frame = time }
            if preview { timing.preview = time }
            return (time, frame, preview)
        }
        if takePreview {
            let image = CIImage(cvPixelBuffer: pixels)
            let scale = 540 / max(1, image.extent.width)
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let picture = context.createCGImage(small, from: small.extent) { previewInput.yield(picture) }
        }
        // A frame that can't be converted is skipped: the next one comes a quarter of a second later.
        if takeFrame, let bitmap = try? VideoFrames.bitmap(pixels, longestSide: 1280, with: context) {
            frameInput.yield(Frame(bitmap: bitmap, time: time))
        }
    }
}

/// The back camera's capture session, only ever touched on its own queue, which is this
/// actor's executor; its frames go to a feed on a second queue. Each start and stop names
/// the session it is for, and a stop for any other session than the one the camera runs for
/// does nothing: a session given up while the camera started can't stop a later one's. A
/// camera for photos also takes stills, at the photo preset; one for following streams at 1080p.
actor Camera {
    enum Failure: Error {
        case unavailable
        /// The photo output finished without a photo.
        case noPhoto
    }

    private let queue = DispatchSerialQueue(label: "Träffbild camera")
    private let frameQueue = DispatchQueue(label: "Träffbild camera frames")
    private let capture = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let takesPhotos: Bool
    private var configured = false
    /// The session the camera runs for, while it runs.
    private var owner: Int?

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Whether the phone has a back camera, looked up once.
    static let isAvailable = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil

    init(takesPhotos: Bool = false) {
        self.takesPhotos = takesPhotos
    }

    /// Starts the camera for session `owner`, upright for a phone held up, its frames to `feed`.
    func start(feeding feed: FrameFeed, for owner: Int) throws {
        if !configured {
            capture.beginConfiguration()
            defer { capture.commitConfiguration() }
            capture.sessionPreset = takesPhotos ? .photo : .hd1920x1080
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device), capture.canAddInput(input)
            else { throw Failure.unavailable }
            capture.addInput(input)
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            guard capture.canAddOutput(output) else { throw Failure.unavailable }
            capture.addOutput(output)
            if takesPhotos {
                guard capture.canAddOutput(photoOutput) else { throw Failure.unavailable }
                capture.addOutput(photoOutput)
            }
            for connection in [output.connection(with: .video), photoOutput.connection(with: .video)].compactMap(\.self)
            where connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            configured = true
        }
        output.setSampleBufferDelegate(feed, queue: frameQueue)
        capture.startRunning()
        self.owner = owner
    }

    /// A still for session `owner`, as the photo output encodes it (HEIC or JPEG), upright.
    func takePhoto(for owner: Int) async throws -> Data {
        guard takesPhotos, self.owner == owner, capture.isRunning else { throw Failure.unavailable }
        // The output keeps no hold on its delegate: this one lives until the photo comes.
        let delegate = PhotoDelivery()
        photoOutput.capturePhoto(with: AVCapturePhotoSettings(), delegate: delegate)
        return try await delegate.photo()
    }

    /// Stops the camera if it runs for session `owner`.
    func stop(for owner: Int) {
        guard self.owner == owner else { return }
        capture.stopRunning()
        output.setSampleBufferDelegate(nil, queue: nil)
        self.owner = nil
    }
}

/// One photo on its way from the photo output to whoever waits for it, whichever comes first:
/// the photo or the wait.
final class PhotoDelivery: NSObject, AVCapturePhotoCaptureDelegate, Sendable {
    private enum Step {
        case waiting(CheckedContinuation<Data, any Error>?)
        case done(Result<Data, any Error>)
    }

    private let step = Mutex(Step.waiting(nil))

    func photo() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let result = step.withLock { step -> Result<Data, any Error>? in
                if case .done(let result) = step { return result }
                step = .waiting(continuation)
                return nil
            }
            if let result { continuation.resume(with: result) }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if let error {
            deliver(.failure(error))
        } else if let data = photo.fileDataRepresentation() {
            deliver(.success(data))
        } else {
            deliver(.failure(Camera.Failure.noPhoto))
        }
    }

    /// Called last for every request: one that ended without a photo still ends the wait.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        deliver(.failure(error ?? Camera.Failure.noPhoto))
    }

    /// The first result is the one delivered, now or to the wait still to come; any later one is dropped.
    private func deliver(_ result: Result<Data, any Error>) {
        let waiting = step.withLock { step -> CheckedContinuation<Data, any Error>? in
            guard case .waiting(let continuation) = step else { return nil }
            step = .done(result)
            return continuation
        }
        waiting?.resume(with: result)
    }
}

/// Shots followed as they come, from a recording or the camera: the tracker's shots in the
/// order found, and how far it has got. Each reading or watching is a session: stopping, or
/// starting another, ends it, and from then on nothing of it is written here, whatever it was
/// waiting for when it ended.
@MainActor
@Observable
final class Tracking {
    enum Source {
        case recording
        case camera
    }

    enum State: Equatable {
        case idle
        /// The camera asked for and starting.
        case starting
        /// A recording being read, how far (0-1).
        case reading(Double)
        /// A recording whose reading the system broke off when the app left the screen: it
        /// goes on from where it was (`resume`).
        case interrupted
        case finished
        case watching
        case paused
        case failed(String)
    }

    /// Frames a second read from a recording.
    static let framesPerSecond = 4.0

    private(set) var state = State.idle
    private(set) var source: Source?
    private(set) var shots: [TrackedShot] = []
    /// Bullet diameter, mm.
    private(set) var caliber = Caliber.twentyTwo.diameter
    /// When the recording was made, or when watching began: shot times count from here.
    private(set) var start = Date.now
    /// The recording's length, seconds.
    private(set) var duration: Double?
    /// The camera's latest picture, and where the tracker found the black disk, in the
    /// pixels of its frames (`frameSize`).
    private(set) var preview: CGImage?
    private(set) var disk: PixelEllipse?
    private(set) var frameSize = CGSize(width: 1, height: 1)
    /// The card is in view but too small in the latest frame to see a hole in.
    private(set) var tooSmall = false
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// The session now running; each stop and start moves it on.
    @ObservationIgnored private var session = 0
    /// One camera for as long as this lives, so its starts and stops follow each other on its queue.
    @ObservationIgnored private let camera = Camera()
    @ObservationIgnored private var feed: FrameFeed?
    /// The copy of a recording made for reading it, removed when it is done with.
    @ObservationIgnored private var copy: URL?
    /// A reading's tracker and its frames, kept while it is interrupted, and the last frame read.
    @ObservationIgnored private var reading: (worker: TrackingWorker, frames: VideoFrames, last: Double?)?

    var isActive: Bool { state != .idle }

    /// When a shot was fired, as near as the tracker saw it.
    func date(of shot: TrackedShot) -> Date {
        start.addingTimeInterval(shot.appeared)
    }

    /// Reads a recording (`url`, a copy the app owns and removes when done) about four frames
    /// a second.
    func read(_ url: URL, caliber: Double) {
        begin(.recording, caliber: caliber)
        let session = session
        copy = url
        state = .reading(0)
        let worker = TrackingWorker(caliber: caliber)
        tasks.append(Task {
            let asset = AVURLAsset(url: url)
            // Without a length the progress bar stays empty; without a date the series are dated today.
            let duration = try? await asset.load(.duration).seconds
            let made = try? await asset.load(.creationDate)
            let date = try? await made?.load(.dateValue)
            guard isCurrent(session) else { return }
            self.duration = duration
            if let date { start = date }
            await readFrames(VideoFrames(url, perSecond: Self.framesPerSecond), with: worker, for: session)
        })
    }

    /// Reads `frames` through `worker` for `session` until the recording ends, it fails, or
    /// the system breaks the reading off as the app leaves the screen: then the worker and
    /// how far it got are kept for `resume`.
    private func readFrames(_ frames: VideoFrames, with worker: TrackingWorker, for session: Int) async {
        reading = (worker, frames, reading?.last)
        do {
            for try await (frame, time) in frames {
                let seen = await worker.process(frame, at: time)
                guard isCurrent(session) else { return }
                reading?.last = time
                shots += seen.shots
                tooSmall = seen.tooSmall
                if let duration, duration > 0 { state = .reading(min(1, time / duration)) }
            }
            guard isCurrent(session) else { return }
            state = .finished
        } catch {
            guard isCurrent(session) else { return }
            if (error as? AVError)?.code == .operationInterrupted {
                state = .interrupted
                return
            }
            state = .failed("Kunde inte läsa filmen. Välj en annan.")
        }
        reading = nil
        if let copy { remove(copy) }
    }

    /// Follows the card through the back camera.
    func watch(caliber: Double) async {
        begin(.camera, caliber: caliber)
        let session = session
        state = .starting
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            guard isCurrent(session) else { return }
            state = .failed("Träffbild får inte använda kameran. Slå på den under Inställningar > Integritet > Kamera.")
            return
        }
        guard isCurrent(session) else { return }
        let feed = FrameFeed()
        self.feed = feed
        do {
            try await camera.start(feeding: feed, for: session)
        } catch {
            guard isCurrent(session) else { return }
            state = .failed("Kunde inte starta kameran.")
            return
        }
        // Ended while the camera started: its start is undone (another session's camera, started
        // since, is left running).
        guard isCurrent(session) else {
            await camera.stop(for: session)
            return
        }
        state = .watching
        tasks.append(Task {
            for await picture in feed.previews {
                guard isCurrent(session) else { return }
                preview = picture
            }
        })
        let worker = TrackingWorker(caliber: caliber)
        tasks.append(Task {
            for await frame in feed.frames {
                let seen = await worker.process(frame.bitmap, at: frame.time)
                guard isCurrent(session) else { return }
                frameSize = CGSize(width: frame.bitmap.width, height: frame.bitmap.height)
                disk = seen.disk
                tooSmall = seen.tooSmall
                shots += seen.shots
            }
        })
    }

    /// A recording that could not be opened.
    func couldNotOpen() {
        begin(.recording, caliber: caliber)
        state = .failed("Kunde inte öppna filmen. Välj en annan.")
    }

    func pause() {
        guard state == .watching else { return }
        feed?.pause(true)
        state = .paused
    }

    /// Goes on watching after a pause, or reading an interrupted recording from the frame
    /// after the last one read, with the same tracker.
    func resume() {
        switch state {
        case .paused:
            feed?.pause(false)
            state = .watching
        case .interrupted:
            guard let reading else { return }
            let session = session
            let frames = reading.last.map { reading.frames.resuming(after: $0) } ?? reading.frames
            state = .reading(duration.map { $0 > 0 ? min(1, (reading.last ?? 0) / $0) : 0 } ?? 0)
            tasks.append(Task { await readFrames(frames, with: reading.worker, for: session) })
        default:
            return
        }
    }

    /// Stops reading or watching; the shots found stay on the card.
    func stop() {
        let ended = session
        session += 1
        tasks.forEach { $0.cancel() }
        tasks = []
        feed?.finish()
        let camera = camera
        Task { await camera.stop(for: ended) }
        (feed, preview, disk, tooSmall, reading) = (nil, nil, nil, false, nil)
        if let copy { remove(copy) }
        state = .idle
    }

    /// Whether `session` is still the one running, and its task not cancelled.
    private func isCurrent(_ session: Int) -> Bool {
        !Task.isCancelled && session == self.session
    }

    private func begin(_ source: Source, caliber: Double) {
        stop()
        self.source = source
        self.caliber = caliber
        shots = []
        duration = nil
        start = .now
    }

    /// Removes the copy the app made of a recording.
    private func remove(_ url: URL) {
        // Only the app's own copy in its temporary folder; if it is already gone there is nothing to do.
        try? FileManager.default.removeItem(at: url)
        if copy == url { copy = nil }
    }
}

/// A video picked in Photos, copied into the app's temporary folder for reading.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let copy = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}
