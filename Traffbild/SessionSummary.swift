import SwiftData
import SwiftUI
import TraffbildCore

/// What a session adds up to (docs/MVP.md, "Session summary"): its total, the inner tens and
/// the holes to check with a gauge, where the group sits in mm and as a clock, how big it is,
/// its mean radius, and how far to move the hits, in clicks too once the sight's click value is
/// set in Inställningar. Shown as a session ends on Skjut, and on its page in Sessioner; its
/// sections go in a list.
struct SessionSummary: View {
    let session: Session
    @AppStorage(SettingKey.clickMM) private var clickMM = 0.0

    var body: some View {
        let stats = session.stats
        Section {
            Group {
                HStack(alignment: .firstTextBaseline, spacing: Space.two) {
                    Text("Summa")
                        .font(.headline)
                    Spacer(minLength: 0)
                    Text("\(stats.total)")
                        .font(.display(.largeTitle))
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                if let perSeries = Self.perSeries(stats) {
                    StatRow(label: "Per serie", value: perSeries)
                        .accessibilityValue(stats.seriesTotals.map(String.init).joined(separator: ", "))
                }
            }
            .listRowBackground(Palette.surface)
        }
        Section {
            Group {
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
                    StatRow(label: "Flytta träffarna", value: Self.moveText(sightCorrection(mpi, clickMM: clickMM > 0 ? clickMM : nil)))
                }
            }
            .listRowBackground(Palette.surface)
        } header: {
            SectionHeading("Siffror")
        }
    }

    /// "45 · 47 · 44": each series' total, with two series or more; with one it is the sum.
    nonisolated static func perSeries(_ stats: SessionStats) -> String? {
        stats.seriesTotals.count >= 2 ? stats.seriesTotals.map(String.init).joined(separator: " · ") : nil
    }

    /// "6,0 mm åt höger (2 klick), 8,0 mm uppåt (2 klick)": where the hits should go, which is
    /// where the rear sight goes; clicks once the click value is known. A move under 0,05 mm is
    /// left out, and with neither left, "Ingen".
    nonisolated static func moveText(_ correction: SightCorrection) -> String {
        let moves = [correction.horizontal, correction.vertical].filter { $0.mm >= 0.05 }.map { move in
            "\(millimetres(move.mm)) \(word(move.direction))" + (move.clicks.map { " (\($0) klick)" } ?? "")
        }
        return moves.isEmpty ? "Ingen" : moves.joined(separator: ", ")
    }

    private nonisolated static func word(_ direction: SightCorrection.Direction) -> String {
        switch direction {
        case .right: "åt höger"
        case .left: "åt vänster"
        case .up: "uppåt"
        case .down: "nedåt"
        }
    }
}

/// A section's heading, in the muted colour: the system's header grey only nearly passes on this
/// ground. The same in every list.
struct SectionHeading: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text).foregroundStyle(Palette.muted)
    }
}

/// A number with what it is, read as one.
struct StatRow: View {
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

/// The summary as a session ends on Skjut, over the board until the shooter is done with it.
struct SessionSummarySheet: View {
    let session: Session
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List {
                SessionSummary(session: session)
                Section {
                    Text("Sessionen är sparad i Sessioner.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .listRowBackground(Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.ground)
            .navigationTitle("Sammanfattning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klar", action: done)
                }
            }
        }
    }
}

#Preview("Sammanfattning") {
    SessionSummarySheet(session: PreviewData.newestSession) {}
        .modelContainer(PreviewData.container)
}
