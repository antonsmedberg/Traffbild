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
    var origin: ShotOrigin
}

extension [Shot] {
    /// The hole a touch at `point` lands on: within the gauge's radius and 1.5 mm.
    func index(near point: Point, caliber: Double) -> Int? {
        firstIndex { hypot($0.x - point.x, $0.y - point.y) <= gauge(for: caliber) / 2 + 1.5 }
    }
}

/// Skjut: a fresh card on the 3D board. Tap the holes in, move them and take them away; the
/// strip keeps score. A photo of the card (camera, Photos or Files) is reviewed and saved as
/// a session, and its holes come onto the board; shots followed through the camera or a
/// recording arrive one by one, each series of five on a card of its own and all of them in
/// one session.
struct ShootTab: View {
    /// What Photos or Files is open for: a recording to follow, or a photo to review.
    private enum Picking {
        case movie
        case photo
    }

    /// Open the review on the bundled photo at launch (`-samplePhoto`).
    var reviewSample = false
    @Environment(\.modelContext) private var context
    @AppStorage(SettingKey.caliber) private var storedCaliber = Caliber.twentyTwo
    @AppStorage(SettingKey.sheet) private var sheet = BoardSheet.gesab
    @State private var card: [CardShot]
    @State private var nextID: Int
    /// Where this card starts in the atlas's torn shapes, so cards differ.
    @State private var firstShape = Int.random(in: 0..<BoardAssets.variants)
    /// A calibre picked for this card; nil follows the setting.
    @State private var caliberChoice: Caliber?
    @State private var selected: Int?
    @State private var live: Int?
    /// The saved series this card is (a delivered photo's or a followed one): changes here
    /// change it too, each kept as an edit.
    @State private var linked: Series?
    /// The linked series' holes, by the card's hole ids.
    @State private var linkedShots: [Int: StoredShot] = [:]
    /// The session the followed shots are saved in; nil until the first one comes.
    @State private var trackedSession: Session?
    @State private var boardFailed = false
    /// Counts the times a moved hole changed value, for a tick under the finger.
    @State private var valueChanges = 0
    @State private var tracking = Tracking()
    /// The series of the followed shots the card shows; nil before the first.
    @State private var trackedSeries: Int?
    @State private var picking = Picking.movie
    @State private var pickedItem: PhotosPickerItem?
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var showsCamera = false
    /// The camera's photo, reviewed once the camera has closed.
    @State private var captured: Data?
    @State private var review: ReviewRequest?
    @State private var reviewedSample = false

    init(startShots: [Shot] = [], reviewSample: Bool = false) {
        card = startShots.enumerated().map { CardShot(id: $0.offset, shot: $0.element, origin: .photo) }
        nextID = startShots.count
        self.reviewSample = reviewSample
    }

    private var chosenCaliber: Caliber { caliberChoice ?? storedCaliber }
    private var caliber: Double { chosenCaliber.diameter }
    private var shots: [Shot] { card.map(\.shot) }

    var body: some View {
        NavigationStack {
            // In parts, and the longer closures in methods: as one expression the body takes
            // seconds to type-check, and the preview's build gives up.
            following
                // One picker of each kind for films and photos alike: two of a kind on one page
                // would leave one of them dead.
                .photosPicker(isPresented: $showsPhotos, selection: $pickedItem, matching: picking == .movie ? .videos : .images)
                .fileImporter(isPresented: $showsFiles, allowedContentTypes: picking == .movie ? [.movie] : [.jpeg, .heic, .png]) { importFile($0) }
                .fullScreenCover(isPresented: $showsCamera, onDismiss: reviewCaptured) {
                    ImageCaptureView { captured = $0 }
                }
                .fullScreenCover(item: $review) { request in
                    ImageReview(request: request, done: place)
                }
                .task {
                    guard reviewSample, !reviewedSample else { return }
                    reviewedSample = true
                    review = .sample
                }
                // The camera stops when the tab is left; a recording goes on being read.
                .onDisappear { if tracking.source == .camera { tracking.stop() } }
                .sensoryFeedback(trigger: card.count, Self.holeFeedback)
                .sensoryFeedback(.selection, trigger: valueChanges)
        }
    }

    /// The page, kept in step with the calibre setting, the saved series and the followed shots.
    private var following: some View {
        page
            .onChange(of: storedCaliber) { caliberChoice = nil }
            .onChange(of: card) { keepLinked() }
            .onChange(of: caliber) { keepLinked() }
            .onChange(of: tracking.shots.count) { old, _ in receiveTracked(after: old) }
            .onChange(of: pickedItem) { pick() }
    }

    /// A light tap as a hole goes on the card, a firmer one as one comes off.
    private static func holeFeedback(_ old: Int, _ new: Int) -> SensoryFeedback? {
        new > old ? .impact(weight: .light) : .impact(weight: .medium)
    }

    /// The board edge to edge, the score and what it says under it, and the actions on glass
    /// above the tab bar, with the card menu and the hole check. The page scrolls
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
            ShootBar(count: card.count, tracking: tracking, hasCamera: Camera.isAvailable, undo: undo, watch: watch,
                     choosePhoto: { choose(.movie, files: false) }, chooseFile: { choose(.movie, files: true) })
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
        .navigationTitle("Skjut")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                PhotoMenu(hasCamera: Camera.isAvailable, takePhoto: { showsCamera = true },
                          choosePhoto: { choose(.photo, files: false) }, chooseFile: { choose(.photo, files: true) },
                          trySample: { review = .sample })
            }
            // Locked while a hole is checked: the check would change under the finger.
            ToolbarItem(placement: .topBarTrailing) {
                Button("Ny tavla", systemImage: "plus.rectangle", action: newBoard)
                    .disabled(card.isEmpty || selected != nil)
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
                        Text("Tryck där ett hål sitter.")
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
        VStack(alignment: .leading, spacing: Space.one) {
            let cells = shots.cells(caliber: caliber)
            ScoreboardView(last: cells.last, seriesTotal: cells.reduce(0) { $0 + $1.value }, seriesShots: cells.count,
                           seriesLength: Target.shotsPerSeries, innerTens: cells.filter(\.innerTen).count)
            ScoreStrip(cells: cells)
            if tracking.isActive {
                TrackingDetails(tracking: tracking)
            }
            saved
        }
    }

    /// Whether this card is saved, and in which session.
    @ViewBuilder private var saved: some View {
        if let linked, let session = linked.session {
            Label("Sparas som serie \(linked.number) i sessionen \(session.date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "sv_SE"))))",
                  systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(Palette.good)
        }
    }

    /// Opens Photos or Files for a recording or a photo.
    private func choose(_ kind: Picking, files: Bool) {
        picking = kind
        if files { showsFiles = true } else { showsPhotos = true }
    }

    /// What was picked in Photos: a video read from the app's copy, or a photo to review. One
    /// that can't be loaded (iCloud offline, unknown format) says so.
    private func pick() {
        guard let item = pickedItem else { return }
        pickedItem = nil
        let kind = picking
        Task {
            switch kind {
            case .movie:
                guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else {
                    tracking.couldNotOpen()
                    return
                }
                follow(movie.url)
            case .photo:
                review = ReviewRequest(photo: try? await item.loadTransferable(type: Data.self))
            }
        }
    }

    /// A file from another app is lent: a recording is copied while access is granted and
    /// read from the copy, a photo read while it is granted.
    private func importFile(_ result: Result<URL, any Error>) {
        guard case .success(let url) = result else { return }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        switch picking {
        case .movie:
            let copy = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
            do {
                try FileManager.default.copyItem(at: url, to: copy)
            } catch {
                tracking.couldNotOpen()
                return
            }
            follow(copy)
        case .photo:
            review = ReviewRequest(photo: try? Data(contentsOf: url))
        }
    }

    /// The camera has closed: its photo, if it took one, is reviewed.
    private func reviewCaptured() {
        guard let captured else { return }
        self.captured = nil
        review = ReviewRequest(photo: captured)
    }

    private var boardHoles: [BoardHole] {
        card.map { BoardHole(centre: $0.shot.point, caliber: caliber, variant: ($0.id + firstShape) % BoardAssets.variants) }
    }

    /// The one mark on the board: a ring round the hole being checked. Values and flags are
    /// read in the strip, the group in Sessioner.
    private var boardHighlight: BoardHighlight? {
        guard let selected, shots.indices.contains(selected) else { return nil }
        return BoardHighlight(centre: shots[selected].point, gauge: gauge(for: caliber) / 2)
    }

    /// "3 skott. 1: 9 kl 2. 2: 10, kontrollera med mall, kl 11.30. …"
    private var spokenBoard: String {
        guard !shots.isEmpty else { return "Inga skott" }
        let holes = shots.enumerated().map { index, shot in
            let score = shot.scored(caliber: caliber)
            return "\(index + 1): \(score.value)\(score.checkWithGauge ? ", kontrollera med mall," : "") kl \(clockReading(clockAngle(shot.point)))"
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

    private func add(_ shot: Shot, origin: ShotOrigin) {
        guard card.count < Target.shotsPerSeries else { return }
        card.append(CardShot(id: nextID, shot: shot, origin: origin))
        nextID += 1
        live = card.count - 1
        selected = nil
    }

    /// A hole dragged to `point`: placed by hand now, so its position is exact.
    private func move(_ id: Int, to point: Point) {
        guard let index = card.firstIndex(where: { $0.id == id }) else { return }
        let before = card[index].shot.scored(caliber: caliber).value
        card[index].shot = Shot(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10)
        card[index].origin = .tapped
        if card[index].shot.scored(caliber: caliber).value != before { valueChanges += 1 }
    }

    private func remove(_ id: Int) {
        guard let index = card.firstIndex(where: { $0.id == id }) else { return }
        card.remove(at: index)
        selected = nil
        live = nil
    }

    private func undo() {
        if let last = card.last { remove(last.id) }
    }

    private func newBoard() {
        card = []
        selected = nil
        live = nil
        linked = nil
        linkedShots = [:]
        firstShape = Int.random(in: 0..<BoardAssets.variants)
    }

    /// A reviewed photo's holes replace the card, at its calibre, linked to the series they
    /// are saved as (its holes in the same order).
    private func place(_ holes: [Shot], caliber: Caliber, series: Series?) {
        newBoard()
        card = holes.enumerated().map { CardShot(id: nextID + $0.offset, shot: $0.element, origin: .photo) }
        nextID += holes.count
        caliberChoice = caliber
        if let series, series.holes.count == card.count {
            linked = series
            linkedShots = Dictionary(uniqueKeysWithValues: zip(card.map(\.id), series.holes))
        }
    }

    /// Reads a recording (the app's own copy) for its shots.
    private func follow(_ url: URL) {
        trackedSeries = nil
        trackedSession = nil
        tracking.read(url, caliber: caliber)
    }

    private func watch() {
        trackedSeries = nil
        trackedSession = nil
        Task { await tracking.watch(caliber: caliber) }
    }

    /// The followed shots after the first `old` go on the card as they come; each series of
    /// five starts a fresh card at the tracked calibre, saved as the next series of one
    /// session, dated when its first shot was fired. The series then follows the card.
    private func receiveTracked(after old: Int) {
        let origin: ShotOrigin = tracking.source == .camera ? .camera : .recording
        for shot in tracking.shots.dropFirst(old) {
            if shot.series != trackedSeries {
                newBoard()
                trackedSeries = shot.series
                caliberChoice = Caliber(diameter: tracking.caliber)
            }
            add(shot.shot, origin: origin)
            if linked == nil {
                if trackedSession == nil {
                    let session = Session(date: tracking.date(of: shot), caliber: tracking.caliber)
                    context.insert(session)
                    trackedSession = session
                }
                linked = trackedSession?.addSeries()
            }
        }
    }

    /// The saved series this card is follows its holes and calibre: a hole that came in is
    /// added, one tapped in is kept as a missed hole, and a move or a removal is kept as an
    /// edit with where the hole was.
    private func keepLinked() {
        guard let linked else { return }
        let now = Date.now
        for item in card {
            if let stored = linkedShots[item.id] {
                stored.move(to: item.shot, at: now)
            } else {
                linkedShots[item.id] = item.origin == .tapped ? linked.addMissed(item.shot, at: now) : linked.add(item.shot, origin: item.origin)
            }
        }
        let kept = Set(card.map(\.id))
        for (id, stored) in linkedShots where !kept.contains(id) {
            stored.remove(at: now)
            linkedShots[id] = nil
        }
        linked.session?.caliber = caliber
        context.saveNow()
        if card.isEmpty {
            self.linked = nil
        }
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

/// Where a photo of the card comes from: the camera, Photos, Files or the bundled sample.
/// Short in the toolbar; read by its full name.
struct PhotoMenu: View {
    let hasCamera: Bool
    let takePhoto: () -> Void
    let choosePhoto: () -> Void
    let chooseFile: () -> Void
    let trySample: () -> Void

    var body: some View {
        Menu {
            if hasCamera {
                Button("Ta foto", systemImage: "camera", action: takePhoto)
            }
            Button("Foto från Bilder", systemImage: "photo.on.rectangle", action: choosePhoto)
            Button("Foto från Filer", systemImage: "folder", action: chooseFile)
            Button("Prova med exempelfoto", systemImage: "photo", action: trySample)
        } label: {
            Label("Foto", systemImage: "camera.viewfinder")
        }
        .accessibilityLabel("Läs in ett foto av tavlan")
        .accessibilityInputLabels(["Foto", "Läs in ett foto"])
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

#Preview("Foto") {
    PhotoMenu(hasCamera: true, takePhoto: {}, choosePhoto: {}, chooseFile: {}, trySample: {})
        .buttonStyle(.glass)
        .padding()
}

#Preview("Följ skotten") {
    FollowMenu(hasCamera: true, watch: {}, choosePhoto: {}, chooseFile: {})
        .buttonStyle(.glass)
        .padding()
}
