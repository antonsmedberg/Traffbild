import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI
import TraffbildBoard
import TraffbildCore
import UniformTypeIdentifiers

/// A hole on the card, and how it got there. Its id stays while it is on the card, so it
/// keeps its torn shape when other holes come and go.
struct CardShot: Hashable, Identifiable {
    var id: Int
    var shot: Shot
    var origin: SavedSeries.Source
}

/// A card sent to the board from another tab: its holes with their sd, their calibre, and
/// the series they are saved as, which then follows every change on the board.
struct BoardDelivery: Identifiable, Equatable {
    let id = UUID()
    let shots: [Shot]
    let caliber: Caliber
    let series: SavedSeries?

    static func == (a: BoardDelivery, b: BoardDelivery) -> Bool { a.id == b.id }
}

extension [Shot] {
    /// The hole a touch at `point` lands on: within the gauge's radius and 1.5 mm.
    func index(near point: Point, caliber: Double) -> Int? {
        firstIndex { hypot($0.x - point.x, $0.y - point.y) <= gauge(for: caliber) / 2 + 1.5 }
    }
}

/// Skjut: a fresh card on the 3D board. Tap the holes in, move them, take them away, or
/// fire simulated shots one at a time with the active profile; the strip keeps score. A
/// photo's holes arrive here from Foto, and shots followed through the camera or a
/// recording arrive one by one, each series of five on a card of its own.
struct ShootTab: View {
    /// The last card sent from another tab; a new one replaces the card.
    var delivery: BoardDelivery?
    @Environment(\.modelContext) private var context
    @Query(sort: \Profile.created) private var profiles: [Profile]
    @AppStorage(SettingKey.activeProfile) private var activeProfileID = ""
    @AppStorage(SettingKey.distance) private var distance = 25
    @AppStorage(SettingKey.sheet) private var sheet = BoardSheet.gesab
    @State private var card: [CardShot]
    @State private var nextID: Int
    /// Where this card starts in the atlas's torn shapes, so cards differ.
    @State private var firstShape = Int.random(in: 0..<BoardAssets.variants)
    /// A calibre picked for this card; nil follows the active profile.
    @State private var caliberChoice: Caliber?
    @State private var selected: Int?
    @State private var live: Int?
    @State private var random = SeededRandom(seed: UInt32(truncatingIfNeeded: Int(Date.now.timeIntervalSince1970 * 1000)))
    @State private var savedAt: Date?
    /// The saved series this card is (a delivered photo's): changes here change it too.
    @State private var linked: SavedSeries?
    @State private var boardFailed = false
    /// Counts the times a moved hole changed value, for a tick under the finger.
    @State private var valueChanges = 0
    @State private var tracking = Tracking()
    /// The series of the followed shots the card shows; nil before the first.
    @State private var trackedSeries: Int?
    @State private var movieItem: PhotosPickerItem?
    @State private var showsMoviePhotos = false
    @State private var showsMovieFiles = false
    /// Whether the phone has a back camera to follow the card with, looked up once.
    private static let hasCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil

    init(startShots: [Shot] = [], delivery: BoardDelivery? = nil) {
        card = startShots.enumerated().map { CardShot(id: $0.offset, shot: $0.element, origin: .photo) }
        nextID = startShots.count
        self.delivery = delivery
    }

    private var profile: Profile? { profiles.active(activeProfileID) }
    private var chosenCaliber: Caliber { caliberChoice ?? profile?.caliber ?? .twentyTwo }
    private var caliber: Double { chosenCaliber.diameter }
    private var shots: [Shot] { card.map(\.shot) }

    var body: some View {
        NavigationStack {
            // In parts, and the longer closures in methods: as one expression the body takes
            // seconds to type-check, and the preview's build gives up.
            following
                .photosPicker(isPresented: $showsMoviePhotos, selection: $movieItem, matching: .videos)
                .fileImporter(isPresented: $showsMovieFiles, allowedContentTypes: [.movie]) { importMovie($0) }
                // The camera stops when the tab is left; a recording goes on being read.
                .onDisappear { if tracking.source == .camera { tracking.stop() } }
                .sensoryFeedback(trigger: card.count, Self.holeFeedback)
                .sensoryFeedback(.selection, trigger: valueChanges)
        }
    }

    /// The page, kept in step with the profile, a delivered card, the saved series and the
    /// followed shots.
    private var following: some View {
        page
            .onChange(of: activeProfileID) { caliberChoice = nil }
            .onChange(of: delivery?.id, initial: true) { receive() }
            .onChange(of: card) { keepLinked() }
            .onChange(of: caliber) { keepLinked() }
            .onChange(of: tracking.shots.count) { old, _ in receiveTracked(after: old) }
            .onChange(of: movieItem) { pickMovie() }
    }

    /// A light tap as a hole goes on the card, a firmer one as one comes off.
    private static func holeFeedback(_ old: Int, _ new: Int) -> SensoryFeedback? {
        new > old ? .impact(weight: .light) : .impact(weight: .medium)
    }

    /// The board edge to edge, the score and what it says under it, and the actions on glass
    /// above the tab bar, with the card and profile menus and the hole check. The page scrolls
    /// only when it has to: at large text sizes, or with the camera's picture.
    private var page: some View {
        ScrollView {
            VStack(spacing: 16) {
                board
                details
                    .padding(.horizontal, 16)
            }
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.ground)
        .safeAreaBar(edge: .bottom) {
            ShootBar(count: card.count, tracking: tracking, hasCamera: Self.hasCamera, fire: fire, undo: undo, watch: watch,
                     choosePhoto: { showsMoviePhotos = true }, chooseFile: { showsMovieFiles = true })
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
        .navigationTitle("Skjut")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Locked while a hole is checked: a menu would open over the check.
            ToolbarItem(placement: .topBarLeading) {
                CardMenu(sheet: $sheet, caliber: Binding(get: { chosenCaliber }, set: { caliberChoice = $0 }), hasHoles: !card.isEmpty, newBoard: newBoard)
                    .disabled(selected != nil)
            }
            ToolbarItem(placement: .topBarTrailing) {
                ProfileMenu(profiles: profiles, activeID: $activeProfileID, distance: distance)
                    .disabled(selected != nil)
            }
        }
        .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            if let selected, card.indices.contains(selected) {
                HoleCheck(number: selected + 1, shot: card[selected].shot, caliber: caliber) { remove(card[selected].id) }
                    .presentationDetents([.medium, .large])
                    // The board stays in reach above: move the hole and watch the check change.
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
        }
    }

    /// The board, or the drawn target if it can't load; on an empty card, what to do, on glass.
    @ViewBuilder private var board: some View {
        if boardFailed {
            ShootTarget(holes: shots.marks(caliber: caliber, live: live, selected: selected), caliber: caliber, onTap: tap)
                .padding(.horizontal, 16)
        } else {
            BoardView(sheet: sheet, holes: boardHoles, ids: card.map(\.id), highlight: boardHighlight, spoken: spokenBoard,
                      onTap: tap, onMove: move, onRemove: remove, onFailure: { boardFailed = true })
                .overlay(alignment: .bottom) {
                    if card.isEmpty {
                        // The board's own hint says the same to VoiceOver.
                        Text("Tryck där ett hål sitter, eller skjut med din profil.")
                            .font(.footnote.weight(.medium))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .padding(12)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
    }

    /// Under the board: the strip, the followed shots, what the group says, and the series saved.
    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScoreStrip(cells: shots.cells(caliber: caliber))
            if tracking.isActive {
                TrackingDetails(tracking: tracking)
            }
            QuickVerdict(points: shots.map(\.point), caliber: caliber)
            NextSeries(points: shots.map(\.point), caliber: caliber)
            saved
        }
    }

    /// Whether this card is saved, and when it is full and not yet saved, a button to save it.
    @ViewBuilder private var saved: some View {
        if let linked {
            Label("Sparad som serie \(linked.date.formatted(date: .abbreviated, time: .omitted))", systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(Palette.good)
        } else if let savedAt {
            Label("Sparad \(savedAt.formatted(date: .omitted, time: .shortened))", systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(Palette.good)
        } else if card.count == Target.shotsPerSeries {
            Button("Spara serien", systemImage: "tray.and.arrow.down", action: save)
                .buttonStyle(SecondaryButtonStyle())
                .labelStyle(.titleAndIcon)
        }
    }

    /// A video picked in Photos, read from the app's copy; one that can't be loaded (iCloud
    /// offline, unknown format) says so.
    private func pickMovie() {
        guard let item = movieItem else { return }
        movieItem = nil
        Task {
            guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else {
                tracking.couldNotOpen()
                return
            }
            follow(movie.url)
        }
    }

    /// A file from another app is lent: copied while access is granted, read from the copy.
    private func importMovie(_ result: Result<URL, any Error>) {
        guard case .success(let url) = result else { return }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let copy = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
        do {
            try FileManager.default.copyItem(at: url, to: copy)
        } catch {
            tracking.couldNotOpen()
            return
        }
        follow(copy)
    }

    private var boardHoles: [BoardHole] {
        card.map { BoardHole(centre: $0.shot.point, caliber: caliber, variant: ($0.id + firstShape) % BoardAssets.variants) }
    }

    /// The one mark on the board: a ring round the hole being checked. Values and doubt are
    /// read in the strip, the group in Analys.
    private var boardHighlight: BoardHighlight? {
        guard let selected, shots.indices.contains(selected) else { return nil }
        return BoardHighlight(centre: shots[selected].point, gauge: gauge(for: caliber) / 2)
    }

    /// "3 skott. 1: 9 kl 2. 2: 10? kl 11.30. …"
    private var spokenBoard: String {
        guard !shots.isEmpty else { return "Inga skott" }
        let holes = shots.enumerated().map { index, shot in
            let score = shot.score(caliber: caliber)
            return "\(index + 1): \(score.value)\(score.doubtful ? ", osäker" : "") kl \(clockReading(clockAngle(shot.point)))"
        }
        return "\(shots.count) skott. " + holes.joined(separator: ". ")
    }

    private func tap(_ point: Point) {
        if let near = shots.index(near: point, caliber: caliber) {
            selected = near == selected ? nil : near
            return
        }
        add(Shot(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10), origin: .tapped)
    }

    private func fire() {
        if card.count >= Target.shotsPerSeries { newBoard() }
        let model = profile?.shooter.model(distance: Double(distance)) ?? ShooterModel(sigma: 30)
        let p = simulateShot(model, &random)
        add(Shot(x: (p.x * 10).rounded() / 10, y: (p.y * 10).rounded() / 10), origin: .simulated)
    }

    private func add(_ shot: Shot, origin: SavedSeries.Source) {
        guard card.count < Target.shotsPerSeries else { return }
        card.append(CardShot(id: nextID, shot: shot, origin: origin))
        nextID += 1
        live = card.count - 1
        selected = nil
        savedAt = nil
    }

    /// A hole dragged to `point`: placed by hand now, so its position is exact.
    private func move(_ id: Int, to point: Point) {
        guard let index = card.firstIndex(where: { $0.id == id }) else { return }
        let before = card[index].shot.score(caliber: caliber).value
        card[index].shot = Shot(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10)
        card[index].origin = .tapped
        if card[index].shot.score(caliber: caliber).value != before { valueChanges += 1 }
        savedAt = nil
    }

    private func remove(_ id: Int) {
        guard let index = card.firstIndex(where: { $0.id == id }) else { return }
        card.remove(at: index)
        selected = nil
        live = nil
        savedAt = nil
    }

    private func undo() {
        if let last = card.last { remove(last.id) }
    }

    private func newBoard() {
        card = []
        selected = nil
        live = nil
        linked = nil
        firstShape = Int.random(in: 0..<BoardAssets.variants)
    }

    /// A card from another tab replaces this one, at its calibre.
    private func receive() {
        guard let delivery else { return }
        newBoard()
        card = delivery.shots.enumerated().map { CardShot(id: nextID + $0.offset, shot: $0.element, origin: .photo) }
        nextID += delivery.shots.count
        caliberChoice = delivery.caliber
        linked = delivery.series
        savedAt = nil
    }

    /// Reads a recording (the app's own copy) for its shots.
    private func follow(_ url: URL) {
        trackedSeries = nil
        tracking.read(url, caliber: caliber)
    }

    private func watch() {
        trackedSeries = nil
        Task { await tracking.watch(caliber: caliber) }
    }

    /// The followed shots after the first `old` go on the card as they come; each series of
    /// five starts a fresh card at the tracked calibre, and is saved as a series of its own,
    /// dated when it was shot, which then follows the card as the series fills.
    private func receiveTracked(after old: Int) {
        let source: SavedSeries.Source = tracking.source == .camera ? .live : .recording
        for shot in tracking.shots.dropFirst(old) {
            if shot.series != trackedSeries {
                newBoard()
                trackedSeries = shot.series
                caliberChoice = Caliber(diameter: tracking.caliber)
            }
            add(shot.shot, origin: source)
            if linked == nil {
                let series = SavedSeries(date: tracking.date(of: shot), caliber: tracking.caliber, source: source, shots: shots)
                context.insert(series)
                linked = series
            }
        }
    }

    /// The saved series this card is follows its holes and calibre.
    private func keepLinked() {
        guard let linked else { return }
        if card.isEmpty {
            self.linked = nil
            return
        }
        linked.shots = shots
        linked.caliber = caliber
    }

    private func save() {
        let origins = Set(card.map(\.origin))
        let source = origins.count == 1 ? origins.first ?? .tapped : .mixed
        context.insert(SavedSeries(date: .now, caliber: caliber, source: source, shots: shots))
        savedAt = .now
        newBoard()
    }
}

/// The drawn target, when the board can't load: tap where a hole is to add it, tap a hole to
/// pick it; pinch to zoom in on the lines, drag to move round while zoomed (unzoomed, a drag
/// scrolls the page).
struct ShootTarget: View {
    let holes: [HoleMark]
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
            TargetCanvas(holes: holes, half: geometry.half, zoom: geometry.zoom, pan: geometry.pan)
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

/// Under the strip: whether the group's centre sits off the aiming point, in one word.
struct QuickVerdict: View {
    let points: [Point]
    let caliber: Double

    var body: some View {
        if points.count < 3 {
            if !points.isEmpty {
                Text("\(points.count) av 5 skott")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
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

/// "Nästa serie": the total the next five shots most likely make if they spread round the
/// same centre as these, and the band 8 series in 10 land in (exact, from the fitted spread).
struct NextSeries: View {
    let points: [Point]
    let caliber: Double

    var body: some View {
        if points.count >= 3, let fit = fitModel([points]) {
            let next = scoreDistribution(ShooterModel(sigma: fit.sigma, aspect: fit.aspect, bias: fit.bias), caliber: caliber)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Nästa serie")
                    .font(.subheadline.weight(.semibold))
                Text("\(next.median)")
                    .font(.display(.title3))
                Text(Self.band(p10: next.p10, p90: next.p90))
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// "8 av 10 serier: 44–48", or "8 av 10 serier blir 50" when the band is one total.
    nonisolated static func band(p10: Int, p90: Int) -> String {
        p10 == p90 ? "8 av 10 serier blir \(p10)" : "8 av 10 serier: \(p10)–\(p90)"
    }
}

/// The card on the board and the calibre its holes are scored with, in one menu: both are
/// set for a range and seldom changed. A fresh card is here too.
struct CardMenu: View {
    @Binding var sheet: BoardSheet
    @Binding var caliber: Caliber
    let hasHoles: Bool
    let newBoard: () -> Void

    var body: some View {
        Menu {
            Section {
                Button("Ny tavla", systemImage: "plus.rectangle", action: newBoard)
                    .disabled(!hasHoles)
            }
            Section("Tavla") {
                Picker("Tavla", selection: $sheet) {
                    ForEach(BoardSheet.allCases) { Text($0.name).tag($0) }
                }
            }
            Section("Kaliber") {
                Picker("Kaliber", selection: $caliber) {
                    ForEach(Caliber.allCases) { Text($0.name).tag($0) }
                }
            }
        } label: {
            // Text and symbol side by side: a Label in a toolbar shows its symbol alone.
            HStack(spacing: 4) {
                Text("\(sheet.shortName) · \(caliber.name)")
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
        // A toolbar keeps its text from growing past a point: held down, it shows large.
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel("Tavla och kaliber")
        .accessibilityValue("\(sheet.name), \(caliber.name)")
    }
}

/// Where to follow shots from: the camera, live, or a recording from Photos or Files. The
/// pickers are presented by the page: one inside a menu goes when the menu closes. Short on
/// the bar, its symbol alone where words don't fit; read by its full name.
struct FollowMenu: View {
    let hasCamera: Bool
    var compact = false
    let watch: () -> Void
    let choosePhoto: () -> Void
    let chooseFile: () -> Void

    var body: some View {
        Menu {
            if hasCamera {
                Button("Följ med kameran", systemImage: "camera", action: watch)
            }
            Button("Film från Bilder", systemImage: "photo.on.rectangle", action: choosePhoto)
            Button("Film från Filer", systemImage: "folder", action: chooseFile)
        } label: {
            if compact {
                Label("Följ", systemImage: "video")
                    .labelStyle(.iconOnly)
            } else {
                Label("Följ", systemImage: "video")
            }
        }
        .accessibilityLabel("Följ skotten")
        .accessibilityInputLabels(["Följ", "Följ skotten"])
        .accessibilityHint("Räknar nya hål med kameran eller i en film.")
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
    ShootTarget(holes: DemoData.laneNineteen.marks(caliber: 5.6, live: 4), caliber: 5.6) { _ in }
        .padding()
}

#Preview("Snabbt besked") {
    VStack(alignment: .leading, spacing: 12) {
        QuickVerdict(points: Array(DemoData.laneNineteen.prefix(2)).map(\.point), caliber: 5.6)
        QuickVerdict(points: DemoData.laneNineteen.map(\.point), caliber: 5.6)
    }
    .padding()
}

#Preview("Nästa serie") {
    NextSeries(points: DemoData.laneNineteen.map(\.point), caliber: 5.6)
        .padding()
}

#Preview("Tavla och kaliber") {
    @Previewable @State var sheet = BoardSheet.sportec
    @Previewable @State var caliber = Caliber.twentyTwo
    CardMenu(sheet: $sheet, caliber: $caliber, hasHoles: true, newBoard: {})
        .padding()
}

#Preview("Följ skotten") {
    FollowMenu(hasCamera: true, watch: {}, choosePhoto: {}, chooseFile: {})
        .buttonStyle(.glass)
        .padding()
}

#Preview("Profilmeny") {
    ProfileMenu(profiles: Profile.starters(), activeID: .constant(""), distance: 25)
        .padding()
}
