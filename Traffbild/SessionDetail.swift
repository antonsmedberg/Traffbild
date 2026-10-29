import SwiftData
import SwiftUI
import TraffbildCore

/// One session: all its holes on one target with the group's centre, each series on its own
/// score strip, and the numbers the session adds up to.
struct SessionDetail: View {
    let session: Session

    var body: some View {
        let series = session.orderedSeries
        let stats = session.stats
        let holes = series.flatMap { $0.holes.map(\.shot) }
        List {
            Section {
                TargetCanvas(holes: holes.marks(caliber: session.caliber, numbered: false),
                             group: stats.mpi.map { GroupMarks(centre: $0, test: nil) }, half: 115)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card))
                    .listRowInsets(EdgeInsets())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(holes.count == 1 ? "Tavla med 1 skott" : "Tavla med \(holes.count) skott")
                    .accessibilityValue(stats.mpi == nil ? "" : "Krysset är gruppens mitt")
            }
            Section {
                ForEach(series) { one in
                    VStack(alignment: .leading, spacing: Space.one) {
                        Text("Serie \(one.number)")
                            .font(.subheadline.weight(.semibold))
                        ScoreStrip(cells: one.holes.map(\.shot).cells(caliber: session.caliber))
                    }
                    .padding(.vertical, Space.half)
                }
            } header: {
                SectionHeading("Serier")
            }
            Section {
                StatRow(label: "Summa", value: "\(stats.total)")
                StatRow(label: "Inre tior", value: "\(stats.innerTens)")
                StatRow(label: "Kontrollera med mall", value: "\(stats.flagged)")
                if let offset = stats.offset, let clock = stats.clock {
                    StatRow(label: "Gruppens mitt", value: "\(millimetres(offset)) mot kl \(clock)")
                }
                if let size = stats.groupSize {
                    StatRow(label: "Gruppstorlek", value: millimetres(size))
                }
                if let radius = stats.meanRadius {
                    StatRow(label: "Medelradie", value: millimetres(radius))
                }
                if let mpi = stats.mpi {
                    StatRow(label: "Flytta träffarna", value: moveText(sightCorrection(mpi)))
                }
            } header: {
                SectionHeading("Siffror")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.ground)
        .navigationTitle(session.date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "sv_SE"))))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// "6,0 mm åt höger, 8,0 mm uppåt": where the hits should go, which is where the rear sight goes.
    private func moveText(_ correction: SightCorrection) -> String {
        [correction.horizontal, correction.vertical].map { "\(millimetres($0.mm)) \(word($0.direction))" }.joined(separator: ", ")
    }

    private func word(_ direction: SightCorrection.Direction) -> String {
        switch direction {
        case .right: "åt höger"
        case .left: "åt vänster"
        case .up: "uppåt"
        case .down: "nedåt"
        }
    }
}

/// A section's heading, in the muted colour: the system's header grey only nearly passes on this ground.
private struct SectionHeading: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text).foregroundStyle(Palette.muted)
    }
}

/// A number with what it is, read as one.
private struct StatRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        LabeledContent(label) {
            Text(value)
                .monospacedDigit()
                .foregroundStyle(Palette.foreground)
        }
    }
}

#Preview("Session") {
    NavigationStack {
        SessionDetail(session: PreviewData.newestSession)
    }
    .modelContainer(PreviewData.container)
}
