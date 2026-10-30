import SwiftData
import SwiftUI
import TraffbildCore

/// One session: all its holes on one target with the group's centre, each series on its own
/// score strip, and its summary, the same as when it ended.
struct SessionDetail: View {
    let session: Session

    var body: some View {
        let series = session.orderedSeries
        let stats = session.stats
        let holes = series.flatMap { $0.holes.map(\.shot) }
        List {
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
                        ScoreStrip(cells: one.holes.cells(caliber: session.caliber))
                    }
                    .padding(.vertical, Space.half)
                }
                .listRowBackground(Palette.surface)
            } header: {
                SectionHeading("Serier")
            }
            SessionSummary(session: session)
        }
        .scrollContentBackground(.hidden)
        .background(Palette.ground)
        .navigationTitle(session.date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "sv_SE"))))
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Session") {
    NavigationStack {
        SessionDetail(session: PreviewData.newestSession)
    }
    .modelContainer(PreviewData.container)
}
