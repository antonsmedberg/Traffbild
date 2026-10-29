import SwiftData
import SwiftUI
import TraffbildCore

/// Sessioner: every session, newest first, by week. One opens on its target, its series and
/// its numbers; a swipe takes one away.
struct SessionsTab: View {
    @Query(sort: \Session.date, order: .reverse) private var sessions: [Session]
    @Environment(\.modelContext) private var context
    @State private var deleteFailed = false

    var body: some View {
        NavigationStack {
            Group {
                if sessions.isEmpty {
                    ContentUnavailableView("Inga sessioner än", systemImage: "list.bullet.rectangle",
                                           description: Text("Följ skotten eller fotografera en tavla, så sparas sessionen här."))
                } else {
                    List {
                        ForEach(SessionWeek.grouping(sessions)) { week in
                            Section {
                                ForEach(week.sessions) { session in
                                    NavigationLink(value: session) { SessionRow(session: session) }
                                }
                                .onDelete { offsets in delete(offsets.map { week.sessions[$0] }) }
                            } header: {
                                // The system's header grey only nearly passes on this ground.
                                Text(week.title).foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Palette.ground)
            .navigationTitle("Sessioner")
            .navigationDestination(for: Session.self) { SessionDetail(session: $0) }
            .alert("Kunde inte ta bort sessionen", isPresented: $deleteFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Den finns kvar. Försök igen.")
            }
        }
    }

    /// Deleted for good, or, when the save fails, put back as it was.
    private func delete(_ gone: [Session]) {
        gone.forEach(context.delete)
        deleteFailed = !context.saveOrRollback()
    }
}

/// The sessions of one week, Monday to Sunday.
struct SessionWeek: Identifiable {
    /// Weeks as the Swedish calendar counts them: Monday first, numbered by ISO 8601.
    static let calendar = Calendar(identifier: .iso8601)

    let start: Date
    let sessions: [Session]

    var id: Date { start }

    /// "Vecka 44", with the year when it is not this one.
    var title: String {
        let number = Self.calendar.component(.weekOfYear, from: start)
        let year = Self.calendar.component(.yearForWeekOfYear, from: start)
        return year == Self.calendar.component(.yearForWeekOfYear, from: .now) ? "Vecka \(number)" : "Vecka \(number), \(year)"
    }

    /// Newest week first, each newest session first.
    static func grouping(_ sessions: [Session]) -> [SessionWeek] {
        let weeks = Dictionary(grouping: sessions) { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date }
        return weeks.keys.sorted(by: >).map { start in
            SessionWeek(start: start, sessions: (weeks[start] ?? []).sorted { $0.date > $1.date })
        }
    }
}

/// A session in the list: when, how many series at which calibre, and its total.
private struct SessionRow: View {
    let session: Session
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stats = session.stats
        // At the accessibility sizes the total goes under the words, which then keep the width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.one))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.two))
        layout {
            VStack(alignment: .leading, spacing: Space.half) {
                Text(session.date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute().locale(Self.swedish)))
                    .font(.body.weight(.semibold))
                Text(detail(stats))
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text("\(stats.total)")
                .font(.display(.title2))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private static let swedish = Locale(identifier: "sv_SE")

    /// "3 serier, .22, 2 inre tior".
    private func detail(_ stats: SessionStats) -> String {
        let count = stats.seriesTotals.count
        var parts = [count == 1 ? "1 serie" : "\(count) serier", Caliber(diameter: session.caliber).name]
        if stats.innerTens > 0 { parts.append(stats.innerTens == 1 ? "1 inre tia" : "\(stats.innerTens) inre tior") }
        return parts.joined(separator: ", ")
    }
}

#Preview("Sessioner") {
    SessionsTab()
        .modelContainer(PreviewData.container)
}

#Preview("Inga sessioner") {
    SessionsTab()
        .modelContainer(SessionStore.inMemory())
}
