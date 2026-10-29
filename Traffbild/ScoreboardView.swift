import SwiftUI
import TraffbildCore

/// The score at a glance: the last shot largest, and beside it the series total, the session
/// total and the inner tens. Solid, never glass; every number is live text with even digits
/// that rolls to a new value. At the accessibility text sizes the totals go under the shot, one
/// a row with its label beside it.
struct ScoreboardView: View {
    /// The last shot; nil before the first.
    let last: StripCell?
    let seriesTotal: Int
    /// Shots in the series so far, and how many it holds.
    let seriesShots: Int
    let seriesLength: Int
    /// The session's total; nil while there is no session to count.
    var sessionTotal: Int?
    let innerTens: Int
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 64.0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.two))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.two))
        // Side by side, each label under its number; at the accessibility sizes one a row with
        // the label beside its number, so that no word breaks.
        let inline = typeSize.isAccessibilitySize
        let figures = inline ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.one))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Space.three))
        layout {
            lastShot
            Spacer(minLength: 0)
            figures {
                ScoreFigure(value: "\(seriesTotal)", label: "Serie \(seriesShots)/\(seriesLength)", inline: inline)
                if let sessionTotal {
                    ScoreFigure(value: "\(sessionTotal)", label: "Session", inline: inline)
                }
                ScoreFigure(value: "\(innerTens)", label: "Inre tior", inline: inline)
            }
        }
        .padding(.horizontal, Space.two)
        .padding(.vertical, Space.one)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.line, lineWidth: 1) }
        .animation(.snappy, value: last)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resultat")
        .accessibilityValue(spoken)
    }

    private var lastShot: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Senaste")
                .font(.caption)
                .foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: Space.half) {
                Text(last.map { "\($0.value)" } ?? "–")
                    .font(.system(size: heroSize, weight: .bold).width(.condensed))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(last == nil ? Palette.line : Palette.foreground)
                if let last, last.innerTen {
                    Text(verbatim: "x")
                        .font(.display(.title2))
                        .foregroundStyle(Palette.accentText)
                }
                if let last, last.checkWithGauge {
                    Image(systemName: "flag.fill")
                        .font(.title3)
                        .foregroundStyle(Palette.accentText)
                }
            }
            if let decimal = last?.decimal {
                Text("Träning \(tenths(decimal))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
            }
        }
    }

    /// "Senaste 9, inre tia. Serie 27, 3 av 5 skott. Inre tior 1."
    private var spoken: String {
        var parts: [String] = []
        if let last {
            parts.append("Senaste \(last.value)" + (last.innerTen ? ", inre tia" : "") + (last.checkWithGauge ? ", kontrollera med mall" : "")
                + (last.decimal.map { ", träning \(tenths($0))" } ?? ""))
        } else {
            parts.append("Inga skott än")
        }
        parts.append("Serie \(seriesTotal), \(seriesShots) av \(seriesLength) skott")
        if let sessionTotal { parts.append("Session \(sessionTotal)") }
        parts.append("Inre tior \(innerTens)")
        return parts.joined(separator: ". ")
    }
}

/// A total with its label under it, in the scoreboard, or beside it (`inline`).
private struct ScoreFigure: View {
    let value: String
    let label: LocalizedStringKey
    var inline = false

    var body: some View {
        let layout = inline ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.one))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        layout {
            Text(value)
                .font(.display(.title2))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label)
                .font(.caption)
                .foregroundStyle(Palette.muted)
        }
    }
}

#Preview("Resultattavla") {
    VStack(spacing: Space.two) {
        ScoreboardView(last: StripCell(value: 9, innerTen: false, checkWithGauge: false), seriesTotal: 27, seriesShots: 3, seriesLength: 5,
                       sessionTotal: 182, innerTens: 3)
        ScoreboardView(last: StripCell(value: 10, innerTen: true, checkWithGauge: true, decimal: 10.6), seriesTotal: 46, seriesShots: 5,
                       seriesLength: 5, innerTens: 2)
        ScoreboardView(last: nil, seriesTotal: 0, seriesShots: 0, seriesLength: 10, innerTens: 0)
    }
    .padding()
    .background(Palette.ground)
}

#Preview("Resultattavla, mörk och största text") {
    ScoreboardView(last: StripCell(value: 9, innerTen: false, checkWithGauge: false), seriesTotal: 27, seriesShots: 3, seriesLength: 5,
                   sessionTotal: 182, innerTens: 3)
        .padding()
        .background(Palette.ground)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility5)
}
