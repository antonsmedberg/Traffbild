import SwiftData
import SwiftUI
import TraffbildCore

/// A hole on the card, and how it got there.
struct CardShot: Hashable {
    var shot: Shot
    var origin: SavedSeries.Source
}

/// Skjut: tap the holes in on the drawn target, or fire simulated shots one at a time
/// with the active profile; the strip keeps score.
struct ShootTab: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Profile.created) private var profiles: [Profile]
    @AppStorage(SettingKey.activeProfile) private var activeProfileID = ""
    @AppStorage(SettingKey.distance) private var distance = 25
    @State private var card: [CardShot]
    @State private var selected: Int?
    @State private var live: Int?
    @State private var random = SeededRandom(seed: UInt32(truncatingIfNeeded: Int(Date.now.timeIntervalSince1970 * 1000)))
    @State private var savedAt: Date?

    init(startShots: [Shot] = []) {
        card = startShots.map { CardShot(shot: $0, origin: .photo) }
    }

    private var profile: Profile? { profiles.active(activeProfileID) }
    private var caliber: Double { profile?.caliber.diameter ?? Caliber.twentyTwo.diameter }
    private var shots: [Shot] { card.map(\.shot) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ShootTarget(holes: shots.marks(caliber: caliber, live: live, selected: selected),
                                group: groupMarks, caliber: caliber, onTap: tap)
                    VStack(alignment: .leading, spacing: 12) {
                        ScoreStrip(cells: shots.cells(caliber: caliber))
                        ShootButtons(count: card.count, selected: selected, fire: fire, undo: undo, newSeries: newSeries, save: save)
                        QuickVerdict(points: shots.map(\.point), caliber: caliber)
                        if let savedAt {
                            Label("Sparad \(savedAt.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.circle")
                                .font(.footnote)
                                .foregroundStyle(Palette.good)
                        }
                    }
                    .sheetStyle()
                }
                .padding(16)
            }
            .background(Palette.ground)
            .navigationTitle("Skjut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ProfileMenu(profiles: profiles, activeID: $activeProfileID, distance: distance)
                }
            }
        }
    }

    private var groupMarks: GroupMarks? {
        guard card.count >= 2, let mpi = groupStats(shots.map(\.point), caliber: caliber).mpi else { return nil }
        return GroupMarks(centre: mpi, test: card.count >= 3 ? centreTest(shots.map(\.point)) : nil)
    }

    private func tap(_ point: Point) {
        let near = shots.firstIndex { hypot($0.x - point.x, $0.y - point.y) <= gauge(for: caliber) / 2 + 1.5 }
        if let near {
            selected = near == selected ? nil : near
            return
        }
        add(CardShot(shot: Shot(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10), origin: .tapped))
    }

    private func fire() {
        if card.count >= Target.shotsPerSeries { newSeries() }
        let model = profile?.shooter.model(distance: Double(distance)) ?? ShooterModel(sigma: 30)
        let p = simulateShot(model, &random)
        add(CardShot(shot: Shot(x: (p.x * 10).rounded() / 10, y: (p.y * 10).rounded() / 10), origin: .simulated))
    }

    private func add(_ shot: CardShot) {
        guard card.count < Target.shotsPerSeries else { return }
        card.append(shot)
        live = card.count - 1
        selected = nil
        savedAt = nil
    }

    private func undo() {
        if let selected { card.remove(at: selected) } else if !card.isEmpty { card.removeLast() }
        selected = nil
        live = nil
    }

    private func newSeries() {
        card = []
        selected = nil
        live = nil
    }

    private func save() {
        let origins = Set(card.map(\.origin))
        let source = origins.count == 1 ? origins.first ?? .tapped : .mixed
        context.insert(SavedSeries(date: .now, caliber: caliber, source: source, shots: shots))
        savedAt = .now
        newSeries()
    }
}

/// The drawn target: tap where a hole is to add it, tap a hole to pick it; pinch to zoom
/// in on the lines, drag to move round while zoomed (unzoomed, a drag scrolls the page).
struct ShootTarget: View {
    let holes: [HoleMark]
    let group: GroupMarks?
    let caliber: Double
    let onTap: (Point) -> Void
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @GestureState private var pinch = 1.0
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let geometry = TargetGeometry(size: proxy.size, half: 108, zoom: min(8, max(1, zoom * pinch)),
                                          pan: zoom > 1 ? CGSize(width: pan.width + drag.width, height: pan.height + drag.height) : .zero)
            TargetCanvas(holes: holes, group: group, half: geometry.half, zoom: geometry.zoom, pan: geometry.pan)
                .contentShape(Rectangle())
                .onTapGesture { location in onTap(geometry.millimetres(location)) }
                .gesture(MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { value in
                        zoom = min(8, max(1, zoom * value.magnification))
                        if zoom == 1 { pan = .zero }
                    })
                .simultaneousGesture(DragGesture(minimumDistance: 12)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        pan = CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height)
                    }, isEnabled: zoom > 1)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            if zoom > 1 {
                IconButton(title: "Visa hela tavlan", symbol: "arrow.down.right.and.arrow.up.left") {
                    zoom = 1
                    pan = .zero
                }
                .foregroundStyle(.white)
                .background(.black.opacity(0.55), in: Circle())
                .padding(8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tavla")
        .accessibilityValue(holes.isEmpty ? "Inga skott" : "\(holes.count) skott")
        .accessibilityHint("Tryck där ett hål sitter för att lägga till det.")
        .accessibilityAddTraits(.allowsDirectInteraction)
    }
}

private struct ShootButtons: View {
    let count: Int
    let selected: Int?
    let fire: () -> Void
    let undo: () -> Void
    let newSeries: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(count >= Target.shotsPerSeries ? "Skjut nästa serie" : "Skjut", action: fire)
                .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 8) {
                Button(selected.map { "Ta bort \($0 + 1)" } ?? "Ångra", action: undo)
                    .disabled(count == 0)
                Button("Ny serie", action: newSeries)
                    .disabled(count == 0)
                if count == Target.shotsPerSeries {
                    Button("Spara", action: save)
                }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }
}

/// Under the strip: whether the group's centre sits off the aiming point, in one word.
struct QuickVerdict: View {
    let points: [Point]
    let caliber: Double

    var body: some View {
        if points.count < 3 {
            Text(points.isEmpty ? "Tryck på tavlan där ett hål sitter, eller skjut med din profil." : "\(points.count) av 5 skott")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        } else {
            let test = centreTest(points)
            HStack(spacing: 8) {
                Text("Mitten")
                    .font(.subheadline.weight(.semibold))
                VerdictPill(verdict: Verdict(p: test.p ?? 1))
                if test.significant, let direction = test.direction {
                    Text("mot kl \(clockReading(direction.angle))")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// The active profile and distance, for simulated shots.
struct ProfileMenu: View {
    let profiles: [Profile]
    @Binding var activeID: String
    let distance: Int

    var body: some View {
        Menu {
            Picker("Profil", selection: $activeID) {
                ForEach(profiles) { profile in
                    Text(profile.name).tag(profile.id.uuidString)
                }
            }
        } label: {
            Label(profiles.active(activeID).map { "\($0.name) · \(distance) m" } ?? "Profil", systemImage: "person.crop.circle")
                .labelStyle(.titleAndIcon)
                .font(.subheadline)
        }
        .accessibilityLabel("Profil för simulerade skott")
    }
}

#Preview("Skjut") {
    ShootTab(startShots: DemoData.laneNineteen)
        .modelContainer(PreviewData.container)
}

#Preview("Tavla att trycka på") {
    ShootTarget(holes: DemoData.laneNineteen.marks(caliber: 5.6, live: 4), group: nil, caliber: 5.6) { _ in }
        .padding()
}

#Preview("Knappar") {
    ShootButtons(count: 5, selected: nil, fire: {}, undo: {}, newSeries: {}, save: {})
        .padding()
}

#Preview("Snabbt besked") {
    VStack(alignment: .leading, spacing: 12) {
        QuickVerdict(points: [], caliber: 5.6)
        QuickVerdict(points: DemoData.laneNineteen.map(\.point), caliber: 5.6)
    }
    .padding()
}

#Preview("Profilmeny") {
    ProfileMenu(profiles: Profile.starters(), activeID: .constant(""), distance: 25)
        .padding()
}
