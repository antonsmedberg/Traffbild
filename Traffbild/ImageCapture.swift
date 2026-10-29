import AVFoundation
import Observation
import SwiftUI
import TraffbildCore

/// The camera for one photo of the card: its picture, where the black is in it and whether
/// the frame is ready (`Framing`), then the photo. Each start is a session of its own: a stop,
/// or another start, ends it, and from then on nothing of it is written here.
@MainActor
@Observable
final class ImageCapture {
    enum State: Equatable {
        case idle
        case starting
        case live
        case taking
        case failed(String)
    }

    private(set) var state = State.idle
    private(set) var preview: CGImage?
    /// How the latest frame shows the card; nil while it shows no black.
    private(set) var framing: Framing?
    /// The frames `framing` was read in, pixels.
    private(set) var frameSize = CGSize(width: 1, height: 1)
    @ObservationIgnored private let camera = Camera(takesPhotos: true)
    @ObservationIgnored private var feed: FrameFeed?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var session = 0

    func start() async {
        stop()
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
        // Ended while the camera started: its start is undone.
        guard isCurrent(session) else {
            await camera.stop(for: session)
            return
        }
        state = .live
        tasks.append(Task {
            for await picture in feed.previews {
                guard isCurrent(session) else { return }
                preview = picture
            }
        })
        tasks.append(Task {
            for await frame in feed.frames {
                let framing = await Self.framing(of: frame.bitmap)
                guard isCurrent(session) else { return }
                frameSize = CGSize(width: frame.bitmap.width, height: frame.bitmap.height)
                self.framing = framing
            }
        })
    }

    /// The photo, after which the camera stops; nil when it could not be taken, which the
    /// state then says.
    func take() async -> Data? {
        guard state == .live else { return nil }
        let session = session
        state = .taking
        do {
            let photo = try await camera.takePhoto(for: session)
            guard isCurrent(session) else { return nil }
            stop()
            return photo
        } catch {
            guard isCurrent(session) else { return nil }
            state = .failed("Kunde inte ta fotot. Försök igen.")
            return nil
        }
    }

    func stop() {
        let ended = session
        session += 1
        tasks.forEach { $0.cancel() }
        tasks = []
        feed?.finish()
        let camera = camera
        Task { await camera.stop(for: ended) }
        (feed, preview, framing) = (nil, nil, nil)
        state = .idle
    }

    /// Whether `session` is still the one running, and its task not cancelled.
    private func isCurrent(_ session: Int) -> Bool {
        !Task.isCancelled && session == self.session
    }

    @concurrent
    private nonisolated static func framing(of frame: Bitmap) async -> Framing? {
        TraffbildCore.framing(of: frame)
    }
}

/// Ta foto: the camera's picture with the black's outline, white until the card is centred,
/// square-on, near enough and sharp, then green with a tap of the phone; what to change, in
/// words; and the shutter.
struct ImageCaptureView: View {
    let onPhoto: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var capture = ImageCapture()

    private var ready: Bool { capture.framing?.ready == true }

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.two) {
                LivePreview(picture: capture.preview, disk: capture.framing?.ellipse, frameSize: capture.frameSize,
                            outline: ready ? Palette.good : .white, aspect: 3.0 / 4)
                Text(advice)
                    .font(.body.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                if case .failed = capture.state {
                    Button("Försök igen", systemImage: "arrow.clockwise") { Task { await capture.start() } }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Ta foto", systemImage: "camera.shutter.button") { Task { await take() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(capture.state != .live)
                }
            }
            .padding(Space.two)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Palette.ground)
            .navigationTitle("Ta foto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
            }
        }
        .task { await capture.start() }
        .onDisappear { capture.stop() }
        .sensoryFeedback(.success, trigger: ready) { _, now in now }
    }

    /// What to change before the photo, the first thing first.
    private var advice: String {
        switch capture.state {
        case .failed(let message): return message
        case .idle, .starting: return "Kameran startar."
        case .taking: return "Tar fotot."
        case .live:
            guard let framing = capture.framing else { return "Rikta kameran mot tavlan." }
            if !framing.bigEnough { return "Gå närmare, så att det svarta fyller mer av bilden." }
            if !framing.centred { return "Ha det svarta mitt i bilden." }
            if !framing.squareOn { return "Håll kameran rakt framför tavlan." }
            if !framing.sharp { return "Håll stilla tills bilden är skarp." }
            return "Klart. Ta fotot."
        }
    }

    private func take() async {
        guard let photo = await capture.take() else { return }
        onPhoto(photo)
        dismiss()
    }
}

#Preview("Ta foto") {
    ImageCaptureView { _ in }
}
