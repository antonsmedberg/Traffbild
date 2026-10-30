import SwiftUI
import TraffbildCore

/// The score at a glance, on one solid panel: the last shot largest and centred, a line under it
/// with the session's total and its inner tens, and under them the series on the score strip,
/// its total in the strip's own box. Solid, never glass; every number is live text with even
/// digits that rolls to a new value. On an empty card it says where to tap, where the last
/// shot's label goes. At the accessibility text sizes the figures go one under the other.
struct ScoreboardView: View {
    /// The card's shots in order: the last is the largest number, the strip shows them all.
    let cells: [StripCell]
    /// Boxes on the strip: the series' length, or more when the card holds more.
    var slots = Target.shotsPerSeries
    /// The session's total; nil while there is no session to count.
    var sessionTotal: Int?
    let innerTens: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Space.one) {
            ScoreLine(last: cells.last, sessionTotal: sessionTotal, innerTens: innerTens)
                .animation(.snappy, value: cells.last)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Resultat")
            .accessibilityValue(spoken)
            ScoreStrip(cells: cells, slots: slots)
        }
        .sheetStyle()
        .accessibilityElement(children: .contain)
    }

    /// "Senaste 9, inre tia. Serie 27, 3 av 5 skott. Session 182. Inre tior 3."
    private var spoken: String {
        var parts: [String] = []
        if let last = cells.last {
            parts.append("Senaste \(last.value)" + (last.innerTen ? ", inre tia" : "") + (last.checkWithGauge ? ", kontrollera med mall" : "")
                + (last.decimal.map { ", träning \(tenths($0))" } ?? ""))
        } else {
            parts.append("Inga skott än")
        }
        parts.append("Serie \(cells.reduce(0) { $0 + $1.value }), \(cells.count) av \(slots) skott")
        if let sessionTotal { parts.append("Session \(sessionTotal)") }
        parts.append("Inre tior \(innerTens)")
        return parts.joined(separator: ". ")
    }
}

/// The last shot: its value as large as the screen allows, an x for an inner ten, a flag to
/// check it with the gauge, and the training decimal under it. Before the first, in the
/// label's place, where to tap (the board's own hint says the same to VoiceOver).
private struct LastShot: View {
    let last: StripCell?
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 64.0

    var body: some View {
        VStack(spacing: 0) {
            Text(last == nil ? "Tryck där ett hål sitter." : "Senaste")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: Space.half) {
                Text(last.map { "\($0.value)" } ?? "–")
                    .font(.system(size: heroSize, weight: .bold).width(.condensed))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(last == nil ? Palette.muted : Palette.foreground)
                if let last, last.innerTen {
                    Text(verbatim: "x")
                        .font(.display(.title))
                        .foregroundStyle(Palette.accentText)
                }
                if let last, last.checkWithGauge {
                    Image(systemName: "flag.fill")
                        .font(.title3)
                        .foregroundStyle(Palette.foreground)
                }
            }
            if let decimal = last?.decimal {
                Text("Träning \(tenths(decimal))")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
            }
        }
    }
}

/// The last shot centred, and one line of figures under it, the session's total and the inner
/// tens with a hairline between them; at the accessibility sizes one under the other.
private struct ScoreLine: View {
    let last: StripCell?
    let sessionTotal: Int?
    let innerTens: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let figures = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .center, spacing: Space.one))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.two))
        VStack(spacing: Space.one) {
            LastShot(last: last)
            figures {
                if let sessionTotal {
                    InlineFigure(label: "Session", value: sessionTotal)
                    if !typeSize.isAccessibilitySize {
                        Rectangle()
                            .fill(Palette.line)
                            .frame(width: 1, height: Space.three)
                    }
                }
                InlineFigure(label: "Inre tior", value: innerTens)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A figure with its label in front of it, on one baseline.
private struct InlineFigure: View {
    let label: LocalizedStringKey
    let value: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.one) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
            Text("\(value)")
                .font(.display(.title2))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

#Preview("Resultattavla") {
    ScrollView {
        VStack(spacing: Space.two) {
            ScoreboardView(cells: [StripCell(value: 10, innerTen: false, checkWithGauge: false), StripCell(value: 9, innerTen: false, checkWithGauge: false)],
                           sessionTotal: 182, innerTens: 3)
            ScoreboardView(cells: Array(repeating: StripCell(value: 10, innerTen: true, checkWithGauge: true, decimal: 10.6), count: 5),
                           innerTens: 5)
            ScoreboardView(cells: [], slots: 10, innerTens: 0)
        }
        .padding()
    }
    .background(Palette.ground)
}

#Preview("Resultattavla, mörk och största text") {
    ScrollView {
        ScoreboardView(cells: [StripCell(value: 9, innerTen: false, checkWithGauge: false)], sessionTotal: 182, innerTens: 3)
            .padding()
    }
    .background(Palette.ground)
    .preferredColorScheme(.dark)
    .dynamicTypeSize(.accessibility5)
}
