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
                                .listRowBackground(Palette.surface)
                            } header: {
                                SectionHeading("\(week.title)")
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Palette.ground)
            .navigationTitle("Sessioner")
            // The bar steps aside as the list scrolls down, and comes back at the top.
            .toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)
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

/// A session in the list: the day as its title, then the time, how many series at which
/// calibre and the inner tens, and its total. Read as one: "Torsdag 22 oktober, 10:13, 4 serier,
/// .22, 6 inre tior, 190".
struct SessionRow: View {
    let session: Session
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stats = session.stats
        let title = Self.title(session.date)
        let detail = Self.detail(date: session.date, stats: stats, caliber: session.caliber)
        // At the accessibility sizes the total goes under the words, which then keep the width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.one))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.two))
        layout {
            VStack(alignment: .leading, spacing: Space.half) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(detail.joined(separator: " · "))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text("\(stats.total)")
                .font(.display(.title))
                .monospacedDigit()
        }
        .padding(.vertical, Space.half)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([title] + detail + ["\(stats.total)"]).joined(separator: ", "))
    }

    private nonisolated static let swedish = Locale(identifier: "sv_SE")

    /// "Torsdag 22 oktober": the day, the way a line starts.
    nonisolated static func title(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(swedish)).sentenceCased
    }

    /// "10:13", "3 serier", ".22", "2 inre tior": the time, the series at their calibre, and the
    /// inner tens when there are any.
    nonisolated static func detail(date: Date, stats: SessionStats, caliber: Double) -> [String] {
        let count = stats.seriesTotals.count
        var parts = [date.formatted(.dateTime.hour().minute().locale(swedish)), count == 1 ? "1 serie" : "\(count) serier",
                     Caliber(diameter: caliber).name]
        if stats.innerTens > 0 { parts.append(stats.innerTens == 1 ? "1 inre tia" : "\(stats.innerTens) inre tior") }
        return parts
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
