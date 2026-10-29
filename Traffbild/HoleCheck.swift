import SwiftUI
import TraffbildCore

/// Kontrollera: one hole checked against the nearest scoring line, flat and exact, the way
/// a scorer puts the gauge in: the hole, the gauge round it, the line, how far apart they
/// are and the value with its chance.
struct HoleCheck: View {
    let number: Int
    let shot: Shot
    let caliber: Double
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var margins: EdgeMargins { edgeMargins(shot.point, caliber: caliber) }
    private var score: MeasuredScore { shot.score(caliber: caliber) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                LineLoupe(shot: shot, caliber: caliber, margins: margins)
                    .aspectRatio(1.6, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityElement()
                    .accessibilityLabel("Skott \(number) förstorat vid linjen")
                    .accessibilityValue(margins.reading)
                Text(margins.reading)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                figureLayout { figures }
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Ta bort skottet", systemImage: "trash", role: .destructive, action: remove)
                    .buttonStyle(SecondaryButtonStyle())
                    .labelStyle(.titleAndIcon)
            }
            .padding(16)
        }
        .background(Palette.surface)
    }

    // In parts: as one expression the preview's build can't type-check the body in time.
    private var header: some View {
        HStack {
            Text("Skott \(number)")
                .font(.headline)
            Spacer()
            // The frame and shape inside the label: outside it, only the word takes a tap.
            Button { dismiss() } label: {
                Text("Klar")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .font(.body.weight(.semibold))
        }
    }

    /// Side by side, and at the accessibility text sizes one under the other, so no figure is
    /// cut short; the same views either way, so each keeps its identity.
    private var figureLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 18))
    }

    /// The value, the margin to its line and how sure the value is.
    @ViewBuilder private var figures: some View {
        Figure(value: "\(score.value)\(score.doubtful ? "?" : "")", label: "valör")
        if let margin = margins.margin {
            Figure(value: millimetres(margin), label: "marginal")
        }
        if shot.sd > 0 {
            Figure(value: "\(Int((score.pmf[score.value] * 100).rounded())) %", label: "säkert")
        }
    }

    /// What the circle is, and the other values a measured hole could have.
    private var caption: String {
        let size = gauge(for: caliber).formatted(.number.precision(.fractionLength(1...2)).locale(Locale(identifier: "sv_SE")))
        let gaugeText = "Ringen runt hålet är mallen, \(size) mm."
        guard score.doubtful else { return gaugeText }
        let others = score.alternatives.filter { $0 != score.value }.map { "\($0) (\(Int((score.pmf[$0] * 100).rounded())) %)" }
        return others.isEmpty ? gaugeText : gaugeText + " Kan också vara " + others.joined(separator: " eller ") + "."
    }
}

/// The print round a hole, enlarged: the hole at its bullet's size, the gauge round it, the
/// nearest scoring line in blue, and the gap between the gauge's edge and that line in orange.
struct LineLoupe: View {
    let shot: Shot
    let caliber: Double
    let margins: EdgeMargins

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Ink.backdrop))
            let frame = framing
            let scale = min(size.width, size.height) / (2 * frame.half)
            var mm = context
            mm.translateBy(x: size.width / 2, y: size.height / 2)
            mm.scaleBy(x: scale, y: scale)
            mm.translateBy(x: -frame.centre.x, y: -frame.centre.y)
            TargetPrint.draw(in: &mm)
            let point = 1 / scale
            if let line = nearestLine {
                // The scoring edge is the outside of the printed line.
                mm.stroke(TargetPrint.circle(line.radius), with: .color(Ink.region), lineWidth: 1.5 * point)
                let gap = Path { path in
                    path.move(to: line.gaugeEdge)
                    path.addLine(to: line.onLine)
                }
                mm.stroke(gap, with: .color(.white), style: StrokeStyle(lineWidth: 4 * point, lineCap: .round))
                mm.stroke(gap, with: .color(Ink.centre), style: StrokeStyle(lineWidth: 2 * point, lineCap: .round))
            }
            HolePainter.draw([HoleMark(id: 0, point: shot.point, number: nil, diameter: caliber, gauge: gauge(for: caliber),
                                       doubtful: shot.score(caliber: caliber).doubtful)], in: &mm, scale: scale)
        }
    }

    /// The scoring line nearest the gauge's inner edge, and the two ends of the gap between
    /// them on the ray from the target centre through the hole (mm, y down as drawn).
    private var nearestLine: (radius: Double, gaugeEdge: CGPoint, onLine: CGPoint)? {
        let r = shot.point.radius
        guard r > 0 else { return nil }
        let toOwn = margins.margin ?? .infinity
        let toNext = margins.toNext ?? .infinity
        guard toOwn.isFinite || toNext.isFinite else { return nil }
        let radius = toOwn <= toNext ? ringRadius(margins.value) : ringRadius(margins.value + 1)
        let ux = shot.x / r
        let uy = -shot.y / r
        let edge = r - gauge(for: caliber) / 2
        return (radius, CGPoint(x: edge * ux, y: edge * uy), CGPoint(x: radius * ux, y: radius * uy))
    }

    /// Centred between the gauge and the line, wide enough for both and a little of the print round them.
    private var framing: (centre: CGPoint, half: Double) {
        let g = gauge(for: caliber) / 2
        let hole = CGPoint(x: shot.x, y: -shot.y)
        guard let line = nearestLine else { return (hole, 3 * g) }
        let xs = [hole.x - g, hole.x + g, line.onLine.x]
        let ys = [hole.y - g, hole.y + g, line.onLine.y]
        let centre = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
        let reach = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!) / 2
        return (centre, max(3 * g, reach + 2.5))
    }
}

/// A number with a small label under it.
struct Figure: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.display(.title2))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Rör linjen") {
    HoleCheck(number: 2, shot: Shot(x: 52.79, y: 0), caliber: 5.6) {}
}

#Preview("Nära tian, osäker") {
    HoleCheck(number: 1, shot: Shot(x: 0.33, y: 27.9, sd: 0.44), caliber: 5.6) {}
}

#Preview("Grovkaliber") {
    LineLoupe(shot: Shot(x: 60, y: 0), caliber: 9, margins: edgeMargins(Point(x: 60, y: 0), caliber: 9))
        .frame(height: 220)
        .padding()
}
