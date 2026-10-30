import SwiftUI
import TraffbildCore

/// One shot's box on the score sheet strip.
struct StripCell: Hashable {
    var value: Int
    var innerTen: Bool
    /// Within 150 µm of a ring's edge, or twice its uncertainty: "Kontrollera med mall", a flag.
    var checkWithGauge: Bool
    /// Found in a photo, not yet confirmed.
    var pending = false
    /// The training decimal, where it is to be shown.
    var decimal: Double?
}

extension [Shot] {
    func cells(caliber: Double) -> [StripCell] {
        map { shot in
            let score = shot.scored(caliber: caliber)
            return StripCell(value: score.value, innerTen: score.innerTen, checkWithGauge: score.checkWithGauge)
        }
    }
}

/// The score sheet strip: a box per shot (at least five) and the total, with a flag where a
/// hole is to be checked with the gauge and an x for an inner ten. The flag is black or white:
/// orange is the app's one accent, and marks inner tens.
struct ScoreStrip: View {
    let cells: [StripCell]
    var slots = Target.shotsPerSeries
    /// A box of its own, on the card colour; without it, the strip lies on the card it is on,
    /// with only the lines between its boxes.
    var framed = true

    private var total: Int { cells.reduce(0) { $0 + $1.value } }
    private var innerTens: Int { cells.filter(\.innerTen).count }
    private var count: Int { max(slots, cells.count) }

    var body: some View {
        StripLayout {
            ForEach(0..<count, id: \.self) { index in
                StripBox(number: index + 1, cell: index < cells.count ? cells[index] : nil, framed: framed)
            }
            StripTotal(total: cells.isEmpty ? nil : total, innerTens: innerTens)
        }
        // On the score sheet's own colour, wherever it stands: the small box numbers keep their
        // contrast on the ground too.
        .background(framed ? Palette.surface : .clear)
        .clipShape(RoundedRectangle(cornerRadius: Radius.inner))
        .overlay {
            if framed {
                RoundedRectangle(cornerRadius: Radius.inner).strokeBorder(Palette.line, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Poäng")
        .accessibilityValue(spoken)
    }

    /// "10 inre tia, 9 kontrollera med mall, 8; summa 27": the strip read aloud in one go.
    private var spoken: String {
        guard !cells.isEmpty else { return "Inga skott" }
        let shots = cells.map { cell in
            var words = ["\(cell.value)"]
            if cell.innerTen { words.append("inre tia") }
            if cell.checkWithGauge { words.append("kontrollera med mall") }
            if cell.pending { words.append("inte bekräftat") }
            return words.joined(separator: " ")
        }
        return shots.joined(separator: ", ") + "; summa \(total)"
    }
}

/// The strip's boxes in one row, the total a little wider and never narrower than it needs;
/// when a box's text outgrows its share (the largest text sizes), the boxes in two rows (3 and 2
/// of five, 5 and 5 of ten) and the total on a row of its own. The views stay the same either
/// way: only their places change.
struct StripLayout: Layout {
    private static let totalWeight = 1.35

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width }
        return CGSize(width: width, height: rows(width: width, subviews: subviews).reduce(0) { $0 + $1.height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, width) in zip(row.indices, row.widths) {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: row.height))
                x += width
            }
            y += row.height
        }
    }

    private func rows(width: Double, subviews: Subviews) -> [(indices: [Int], widths: [Double], height: Double)] {
        let last = subviews.count - 1
        guard last >= 0 else { return [] }
        func row(_ indices: [Int]) -> (indices: [Int], widths: [Double], height: Double) {
            let weights = indices.map { $0 == last ? Self.totalWeight : 1 }
            var widths = weights.map { width * $0 / weights.reduce(0, +) }
            // The total is never squeezed below what it needs ("Summa" beside ten boxes): the
            // boxes share what is left.
            if let at = indices.firstIndex(of: last), indices.count > 1 {
                let total = min(width, max(widths[at], subviews[last].sizeThatFits(.unspecified).width))
                let box = (width - total) / Double(indices.count - 1)
                widths = indices.map { $0 == last ? total : box }
            }
            let height = zip(indices, widths).map { subviews[$0].sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
            return (indices, widths, height)
        }
        let single = row(Array(0...last))
        let fits = zip(single.indices, single.widths).allSatisfy { subviews[$0].sizeThatFits(.unspecified).width <= $1 }
        guard !fits else { return [single] }
        let perRow = (last + 1) / 2
        return stride(from: 0, to: last, by: perRow).map { row(Array($0..<min($0 + perRow, last))) } + [row([last])]
    }
}

/// A hairline on a box's trailing and bottom edges; the strip's border covers the outer ones.
/// Unframed, only the lines between the boxes.
private struct StripLines: ViewModifier {
    let framed: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: 1) }
            .overlay(alignment: .bottom) {
                if framed {
                    Rectangle().fill(Palette.line).frame(height: 1)
                }
            }
    }
}

private struct StripBox: View {
    let number: Int
    let cell: StripCell?
    var framed = true

    var body: some View {
        VStack(spacing: 0) {
            Text("\(number)")
                .font(.caption2)
                .foregroundStyle(Palette.muted)
            Text(cell.map { "\($0.value)" } ?? "–")
                .font(.display(.title3))
                .foregroundStyle(cell == nil ? Palette.muted : Palette.foreground)
        }
        .padding(.vertical, Space.half)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // In the corners, as a scorer marks them: they take no width, so they never push the
        // strip onto two rows.
        .overlay(alignment: .topLeading) {
            if let cell, cell.checkWithGauge {
                Image(systemName: "flag.fill")
                    .font(.caption2)
                    .foregroundStyle(Palette.foreground)
                    .padding(.top, 3)
                    .padding(.leading, 4)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let cell, cell.innerTen {
                Text(verbatim: "x")
                    .font(.display(.footnote))
                    .foregroundStyle(Palette.accentText)
                    .padding(.top, 2)
                    .padding(.trailing, 5)
            }
        }
        .background(cell?.pending == true ? Palette.data.opacity(0.12) : .clear)
        .modifier(StripLines(framed: framed))
    }
}

private struct StripTotal: View {
    let total: Int?
    let innerTens: Int

    var body: some View {
        VStack(spacing: 0) {
            // The inner tens beside the label, as a scorer writes "2x": in the corner they
            // ran into "Summa" once the total had no room to spare.
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("Summa")
                if innerTens > 0 {
                    Text(verbatim: "\(innerTens)x")
                        .fontWeight(.bold)
                }
            }
            .font(.caption2)
            Text(total.map { "\($0)" } ?? "–")
                .font(.display(.title3))
        }
        .padding(.vertical, Space.half)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Palette.ground)
        .background(Palette.foreground)
    }
}

#Preview("Strip") {
    VStack(spacing: 16) {
        ScoreStrip(cells: [StripCell(value: 10, innerTen: true, checkWithGauge: false), StripCell(value: 9, innerTen: false, checkWithGauge: true),
                           StripCell(value: 8, innerTen: false, checkWithGauge: false)])
        ScoreStrip(cells: [])
    }
    .padding()
    .background(Palette.surface)
}

#Preview("Ruta och summa") {
    HStack(spacing: 0) {
        StripBox(number: 1, cell: StripCell(value: 10, innerTen: true, checkWithGauge: true))
        StripBox(number: 2, cell: StripCell(value: 9, innerTen: false, checkWithGauge: false, pending: true))
        StripBox(number: 3, cell: nil)
        StripTotal(total: 19, innerTens: 1)
    }
    .padding()
}
