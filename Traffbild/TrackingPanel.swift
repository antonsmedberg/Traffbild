import SwiftUI
import TraffbildCore

/// While a recording's shots are followed, under the board: how far it has been read, and a
/// timeline of the shots found, in series of five with their totals.
struct TrackingPanel: View {
    let tracking: Tracking

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(status)
                .font(.subheadline.weight(.semibold))
            if case .reading(let progress) = tracking.state {
                ProgressView(value: progress)
                    .accessibilityLabel("Läst av filmen")
            }
            ShotTimeline(shots: tracking.shots, caliber: tracking.caliber, span: span)
            Button(isOver ? "Stäng" : "Avsluta", systemImage: "xmark", action: tracking.stop)
                .buttonStyle(SecondaryButtonStyle())
                .labelStyle(.titleAndIcon)
        }
        .sheetStyle()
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
        case .reading: "Läser filmen · \(count)"
        case .finished: "Filmen är läst · \(count)"
        case .failed(let message): message
        }
    }

    /// The seconds the timeline spans: the recording, or as far as the shots reach.
    private var span: Double {
        max(tracking.duration ?? 0, (tracking.shots.last?.confirmed ?? 0) + 5, 30)
    }
}

/// The shots on a line through time, each series of five in its own colour, and each
/// series' total.
struct ShotTimeline: View {
    let shots: [TrackedShot]
    /// Bullet diameter, mm.
    let caliber: Double
    /// The seconds the line spans.
    let span: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let middle = size.height / 2
                context.stroke(Path { $0.move(to: CGPoint(x: 0, y: middle)); $0.addLine(to: CGPoint(x: size.width, y: middle)) },
                               with: .color(Palette.line), lineWidth: 2)
                for shot in shots {
                    let x = min(size.width - 5, max(5, shot.appeared / max(1, span) * size.width))
                    let dot = Path(ellipseIn: CGRect(x: x - 5, y: middle - 5, width: 10, height: 10))
                    context.fill(dot, with: .color(shot.series.isMultiple(of: 2) ? Palette.data : Palette.fire))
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
        Dictionary(grouping: shots, by: \.series).sorted { $0.key < $1.key }.map { series, shots in
            let total = shots.reduce(0) { $0 + scoreShot($1.fit.shot.point, caliber: caliber).value }
            return "Serie \(series + 1): \(total)" + (shots.count < Target.shotsPerSeries ? " (\(shots.count) skott)" : "")
        }.joined(separator: " · ")
    }
}

#Preview("Läser filmen") {
    TrackingPanel(tracking: Tracking())
        .padding()
        .background(Palette.ground)
}

#Preview("Tidslinje") {
    let shots = DemoData.laneNineteen.enumerated().map { index, shot in
        TrackedShot(number: index + 1, fit: HoleFit(x: shot.x, y: shot.y, sd: shot.sd, fitted: shot.point, correction: 0, method: .fit, score: 1),
                    appeared: Double(index) * 6 + 3, confirmed: Double(index) * 6 + 4)
    }
    ShotTimeline(shots: shots, caliber: 5.6, span: 40)
        .padding()
}
