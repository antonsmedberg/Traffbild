import SwiftData
import SwiftUI
import TraffbildCore

/// One session: its total first, then all its holes on one target with the group's centre,
/// each series on its own score strip, and its figures, the same as when it ended.
struct SessionDetail: View {
    let session: Session

    var body: some View {
        let series = session.orderedSeries
        let stats = session.stats
        let holes = series.flatMap { $0.holes.map(\.shot) }
        List {
            SessionTotal(session: session)
            Section {
                TargetCanvas(holes: holes.marks(caliber: session.caliber, numbered: false), centre: stats.mpi,
                             half: overviewHalf(holes.map(\.point), caliber: session.caliber))
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card))
                    .listRowInsets(EdgeInsets())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(holes.count == 1 ? "Tavla med 1 skott" : "Tavla med \(holes.count) skott")
                    .accessibilityValue(stats.mpi == nil ? "" : "Krysset är gruppens mitt")
                    .listRowBackground(Palette.surface)
            }
            Section {
                ForEach(series) { one in
                    VStack(alignment: .leading, spacing: Space.one) {
                        Text("Serie \(one.number)")
                            .font(.subheadline.weight(.semibold))
                        // On the card itself: no box round the boxes.
                        ScoreStrip(cells: one.holes.cells(caliber: session.caliber), framed: false)
                    }
                    .padding(.vertical, Space.half)
                }
                .listRowBackground(Palette.surface)
            } header: {
                SectionHeading("Serier")
            }
            SessionFigures(session: session)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.ground)
        .navigationTitle(session.date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "sv_SE"))))
        .navigationSubtitle(Self.subtitle(date: session.date, caliber: session.caliber))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// "Torsdag 14:02 · .22": the day of the week and the time, and the calibre.
    nonisolated static func subtitle(date: Date, caliber: Double) -> String {
        date.formatted(.dateTime.weekday(.wide).hour().minute().locale(Locale(identifier: "sv_SE"))).sentenceCased
            + " · " + Caliber(diameter: caliber).name
    }
}

extension String {
    /// The first letter a capital, as a line starts: Swedish writes weekdays and months small.
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}

#Preview("Session") {
    NavigationStack {
        SessionDetail(session: PreviewData.newestSession)
    }
    .modelContainer(PreviewData.container)
}
