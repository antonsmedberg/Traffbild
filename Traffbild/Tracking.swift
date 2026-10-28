import AVFoundation
import CoreTransferable
import Observation
import TraffbildCore
import UniformTypeIdentifiers

/// The tracker on its own actor: frames from a recording arrive while the app goes on, and
/// are taken one at a time, in order.
actor TrackingWorker {
    private var tracker: SequenceTracker

    init(caliber: Double) {
        tracker = SequenceTracker(caliber: caliber)
    }

    func process(_ frame: Bitmap, at time: Double) -> TrackerFrame {
        tracker.process(frame, at: time)
    }
}

/// Shots followed as they come from a recording: the tracker's shots in the order found,
/// and how far it has got.
@MainActor
@Observable
final class Tracking {
    enum State: Equatable {
        case idle
        /// A recording being read, how far (0-1).
        case reading(Double)
        case finished
        case failed(String)
    }

    private(set) var state = State.idle
    private(set) var shots: [TrackedShot] = []
    /// Bullet diameter, mm.
    private(set) var caliber = Caliber.twentyTwo.diameter
    /// When the recording was made: shot times count from here.
    private(set) var start = Date.now
    /// The recording's length, seconds.
    private(set) var duration: Double?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// The copy of a recording made for reading it, removed when it is done with.
    @ObservationIgnored private var copy: URL?

    var isActive: Bool { state != .idle }

    /// When a shot was fired, as near as the tracker saw it.
    func date(of shot: TrackedShot) -> Date {
        start.addingTimeInterval(shot.appeared)
    }

    /// Reads a recording (`url`, a copy the app owns and removes when done) about four frames
    /// a second.
    func read(_ url: URL, caliber: Double) {
        begin(caliber: caliber)
        copy = url
        state = .reading(0)
        tasks.append(Task {
            let asset = AVURLAsset(url: url)
            // Without a length the progress bar stays empty; without a date the series are dated today.
            duration = try? await asset.load(.duration).seconds
            if let made = try? await asset.load(.creationDate), let date = try? await made.load(.dateValue) { start = date }
            let worker = TrackingWorker(caliber: caliber)
            do {
                for try await (frame, time) in VideoFrames(url, perSecond: 4) {
                    let seen = await worker.process(frame, at: time)
                    shots += seen.shots
                    if let duration, duration > 0 { state = .reading(min(1, time / duration)) }
                }
                if !Task.isCancelled { state = .finished }
            } catch {
                if !Task.isCancelled { state = .failed("Kunde inte läsa filmen. Välj en annan.") }
            }
            removeCopy()
        })
    }

    /// A recording that could not be opened.
    func couldNotOpen() {
        begin(caliber: caliber)
        state = .failed("Kunde inte öppna filmen. Välj en annan.")
    }

    /// Stops reading; the shots found stay on the card.
    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        removeCopy()
        state = .idle
    }

    private func begin(caliber: Double) {
        stop()
        self.caliber = caliber
        shots = []
        duration = nil
        start = .now
    }

    private func removeCopy() {
        guard let copy else { return }
        // Only the app's own copy in its temporary folder; if it is already gone there is nothing to do.
        try? FileManager.default.removeItem(at: copy)
        self.copy = nil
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
