import SwiftUI
import TraffbildCore

/// While shots are followed, in the bar under the board, always in view: what is happening in
/// a few words, how far a recording has been read, and pause, resume and stop.
struct TrackingBar: View {
    let tracking: Tracking
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes the buttons go under the status, so no word breaks.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(status)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if case .reading(let progress) = tracking.state {
                    ProgressView(value: progress)
                        .accessibilityLabel("Läst av filmen")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: Radius.card))
            .accessibilityElement(children: .combine)
            // Closures, not method references: those make the preview's build ambiguous here.
            switch tracking.state {
            case .watching:
                Button("Pausa", systemImage: "pause.fill") { tracking.pause() }
                    .labelStyle(.iconOnly)
            case .paused, .interrupted:
                Button("Fortsätt", systemImage: "play.fill") { tracking.resume() }
                    .labelStyle(.iconOnly)
            default:
                EmptyView()
            }
            Button(isOver ? "Stäng" : "Avsluta") { tracking.stop() }
                .lineLimit(1)
        }
        .buttonStyle(.glass)
        .controlSize(.regular)
    }

    private var isOver: Bool {
        switch tracking.state {
        case .finished, .failed: true
        default: false
        }
    }

    /// What is happening, in a few words, with the shots so far.
    private var status: String {
        let count = tracking.shots.count == 1 ? "1 skott" : "\(tracking.shots.count) skott"
        return switch tracking.state {
        case .idle: ""
        case .starting: "Startar kameran"
        case .interrupted: "Filmen pausades när du lämnade appen · \(count)"
        case .reading: tracking.tooSmall ? "Läser filmen · tavlan är för liten i bilden" : "Läser filmen · \(count)"
        case .finished:
            tracking.tooSmall && tracking.shots.isEmpty
                ? "Tavlan var för liten i filmen för att se hålen. Filma närmare eller zooma in." : "Filmen är läst · \(count)"
        case .watching:
            tracking.disk == nil ? "Rikta kameran mot tavlan"
                : tracking.tooSmall ? "Tavlan är för liten i bilden. Zooma in eller gå närmare." : "Följer tavlan · \(count)"
        case .paused: "Pausad · \(count)"
        case .failed(let message): message
        }
    }
}

/// While shots are followed, under the strip: for the camera its picture with the card's lock
/// drawn on it; for both a timeline of the shots found, in series of five with their totals.
struct TrackingDetails: View {
    let tracking: Tracking
    /// Shots in a series, for the series totals.
    var seriesLength = Target.shotsPerSeries

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if tracking.source == .camera {
                LivePreview(picture: tracking.preview, disk: tracking.disk, frameSize: tracking.frameSize)
            }
            ShotTimeline(shots: tracking.shots, caliber: tracking.caliber, span: span, seriesLength: seriesLength)
        }
    }

    /// The seconds the timeline spans: the recording, or as far as the shots reach.
    private var span: Double {
        max(tracking.duration ?? 0, (tracking.shots.last?.confirmed ?? 0) + 5, 30)
    }
}

/// The camera's picture, filling a box round its middle (4:3 unless told), with the black
/// disk's edge as the tracker or the framing check found it.
struct LivePreview: View {
    let picture: CGImage?
    let disk: PixelEllipse?
    /// The frames, in whose pixels `disk` is.
    let frameSize: CGSize
    var outline = Palette.good
    /// Width over height.
    var aspect = 4.0 / 3

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Ink.backdrop))
            guard let picture else { return }
            let (width, height) = (Double(picture.width), Double(picture.height))
            let scale = max(size.width / width, size.height / height)
            let origin = CGPoint(x: (size.width - width * scale) / 2, y: (size.height - height * scale) / 2)
            context.draw(Image(decorative: picture, scale: 1), in: CGRect(x: origin.x, y: origin.y, width: width * scale, height: height * scale))
            guard let disk, frameSize.width > 0 else { return }
            // The tracker's frames and the picture are the same view at different sizes.
            let toView = scale * width / frameSize.width
            let centre = CGPoint(x: origin.x + disk.center.x * toView, y: origin.y + disk.center.y * toView)
            let edge = Path(ellipseIn: CGRect(x: -disk.a * toView, y: -disk.b * toView, width: 2 * disk.a * toView, height: 2 * disk.b * toView))
                .applying(CGAffineTransform(rotationAngle: disk.angle).concatenating(CGAffineTransform(translationX: centre.x, y: centre.y)))
            context.stroke(edge, with: .color(.black.opacity(0.5)), lineWidth: 4)
            context.stroke(edge, with: .color(outline), lineWidth: 2)
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(.rect(cornerRadius: Radius.inner))
        .accessibilityElement()
        .accessibilityLabel("Kamerans bild")
        .accessibilityValue(disk == nil ? "Tavlan syns inte" : "Tavlan hittad")
    }
}

/// The shots on a line through time, each series in its own colour, and each series' total.
struct ShotTimeline: View {
    let shots: [TrackedShot]
    /// Bullet diameter, mm.
    let caliber: Double
    /// The seconds the line spans.
    let span: Double
    /// Shots in a series, for the series totals.
    var seriesLength = Target.shotsPerSeries

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let middle = size.height / 2
                context.stroke(Path { $0.move(to: CGPoint(x: 0, y: middle)); $0.addLine(to: CGPoint(x: size.width, y: middle)) },
                               with: .color(Palette.line), lineWidth: 2)
                for shot in shots {
                    let x = min(size.width - 5, max(5, shot.appeared / max(1, span) * size.width))
                    let dot = Path(ellipseIn: CGRect(x: x - 5, y: middle - 5, width: 10, height: 10))
                    context.fill(dot, with: .color(shot.series(of: seriesLength).isMultiple(of: 2) ? Palette.data : Palette.accent))
                }
            }
            .frame(height: 16)
            if shots.isEmpty {
                Text("Inga skott ännu.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            } else {
                Text(totals)
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tidslinje")
        .accessibilityValue(shots.isEmpty ? "Inga skott ännu" : totals)
    }

    /// "Serie 1: 46 · Serie 2: 28 (3 skott)".
    private var totals: String {
        Dictionary(grouping: shots) { $0.series(of: seriesLength) }.sorted { $0.key < $1.key }.map { series, shots in
            let total = shots.reduce(0) { $0 + scoreShot($1.fit.shot.point, caliber: caliber).value }
            return "Serie \(series + 1): \(total)" + (shots.count < seriesLength ? " (\(shots.count) skott)" : "")
        }.joined(separator: " · ")
    }
}

#Preview("Följer kameran") {
    VStack(spacing: 16) {
        TrackingDetails(tracking: Tracking())
        TrackingBar(tracking: Tracking())
    }
    .padding()
    .background(Palette.ground)
}

#Preview("Kamerans bild") {
    LivePreview(picture: nil, disk: PixelEllipse(center: CGPoint(x: 360, y: 640), a: 160, b: 150, angle: 0.2), frameSize: CGSize(width: 720, height: 1280))
        .padding()
}

#Preview("Tidslinje") {
    let shots = DemoData.laneNineteen.enumerated().map { index, shot in
        TrackedShot(number: index + 1, fit: HoleFit(x: shot.x, y: shot.y, sd: shot.sd, fitted: shot.point, correction: 0, method: .fit, score: 1),
                    appeared: Double(index) * 6 + 3, confirmed: Double(index) * 6 + 4)
    }
    ShotTimeline(shots: shots, caliber: 5.6, span: 40)
        .padding()
}
