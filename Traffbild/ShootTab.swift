import PhotosUI
import SwiftData
import SwiftUI
import TraffbildBoard
import TraffbildCore
import UniformTypeIdentifiers

extension [Shot] {
    /// The hole a touch at `point` lands on: within the gauge's radius and 1.5 mm.
    func index(near point: Point, caliber: Double) -> Int? {
        firstIndex { hypot($0.x - point.x, $0.y - point.y) <= gauge(for: caliber) / 2 + 1.5 }
    }
}

/// Skjut: the session on the 3D board. Tap the holes in, a series at a time ("Starta serie",
/// or the first tap), move them, flag them and take them away; the scoreboard and the strip
/// keep score, and every change is saved. Shots followed through the camera or a recording
/// arrive one by one, a series on each card; a photo of the card is reviewed, saved as
/// a session and put on the board. "Avsluta session" ends the session.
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
    @AppStorage(SettingKey.speakScore) private var speakScore = false
    @AppStorage(SettingKey.shotsPerSeries) private var shotsPerSeries = Target.shotsPerSeries
    @AppStorage(SettingKey.trainingDecimals) private var decimals = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// The card, its session and the following: one state machine for every source.
    @State private var recorder: SessionRecorder
    /// Where this card starts in the atlas's torn shapes, so cards differ.
    @State private var firstShape = Int.random(in: 0..<BoardAssets.variants)
    /// A calibre picked for this card; nil follows the setting.
    @State private var caliberChoice: Caliber?
    @State private var selected: Int?
    @State private var live: Int?
    @State private var boardFailed = false
    /// Counts the times a moved hole changed value, for a tick under the finger.
    @State private var valueChanges = 0
    @State private var picking = Picking.movie
    @State private var pickedItem: PhotosPickerItem?
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var showsCamera = false
    /// The camera's photo, reviewed once the camera has closed.
    @State private var captured: Data?
    @State private var review: ReviewRequest?
    @State private var reviewedSample = false
    @State private var speaker = ShotSpeaker()
    /// The session just ended, summed up.
    @State private var summary: Session?
    /// The series card is open.
    @State private var showsCard = false
    @Namespace private var cardSource
    @Environment(\.designVariants) private var variants
    /// Design B (`-bottom b`, for now): where the controls go, in the tab bar's accessory.
    var bar: ShootBar?
    @Environment(\.dynamicTypeSize) private var typeSize

    init(startShots: [Shot] = [], reviewSample: Bool = false, bar: ShootBar? = nil) {
        recorder = SessionRecorder(startShots)
        self.reviewSample = reviewSample
        self.bar = bar
    }

    private var card: BoardCard { recorder.card }
    private var tracking: Tracking { recorder.tracking }
    private var chosenCaliber: Caliber { caliberChoice ?? storedCaliber }
    private var caliber: Double { chosenCaliber.diameter }
    private var shots: [Shot] { card.shots }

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
                .sensoryFeedback(trigger: ticks, HoleFeedback.haptic)
                .sensoryFeedback(.selection, trigger: valueChanges)
        }
    }

    /// The page, kept in step with the calibre setting and the followed shots.
    private var following: some View {
        page
            .onChange(of: storedCaliber) { caliberChoice = nil }
            .onChange(of: shotsPerSeries, initial: true) { card.capacity = shotsPerSeries }
            .onChange(of: caliber) { card.caliberChanged(to: caliber, in: context) }
            .onChange(of: tracking.shots.count) { old, _ in receiveFollowed(after: old) }
            .onChange(of: ticks) { old, new in say(new.added(since: old)) }
            // A fresh card gets torn shapes of its own.
            .onChange(of: recorder.cardsStarted) { firstShape = Int.random(in: 0..<BoardAssets.variants) }
            .onChange(of: pickedItem) { pick() }
            .onChange(of: AccessoryInputs(shown: controlsInAccessory, selected: selected, caliber: caliber), initial: true) {
                bar?.controls = controlsInAccessory ? controls : nil
            }
    }

    /// What the controls in the tab bar's accessory need that they don't follow by themselves.
    private struct AccessoryInputs: Equatable {
        var shown: Bool
        var selected: Int?
        var caliber: Double
    }

    /// In design B the controls sit in the tab bar's accessory, except at the accessibility text
    /// sizes, which its one height can't hold, and while shots are followed, whose bar says more.
    private var controlsInAccessory: Bool {
        bar != nil && !typeSize.isAccessibilitySize && !tracking.isActive
    }

    private var controls: ShootControls {
        ShootControls(recorder: recorder, caliber: caliber, selected: selected, cardSource: variants.card == .a ? cardSource : nil,
                      undo: undo, flag: flag, toggleSeries: toggleSeries) {
            withAnimation(.snappy) { showsCard = true }
        }
    }

    /// The holes as the feedback sees them: which, and what each scored.
    private var ticks: [HoleTick] {
        card.holes.map { HoleTick(id: $0.id, value: $0.shot.scored(caliber: caliber).value) }
    }

    /// A shot that has just landed, said: to VoiceOver when it runs, otherwise aloud when the
    /// shooter has asked for it in Inställningar.
    private func say(_ added: HoleTick?) {
        guard let added, let hole = card.holes.last, hole.id == added.id else { return }
        let sentence = shotSentence(hole.shot, caliber: caliber, flagged: hole.flagged)
        if voiceOver {
            AccessibilityNotification.Announcement(sentence).post()
        } else if speakScore {
            speaker.say(sentence)
        }
    }

    /// The board edge to edge, the scoreboard with the strip under it, the controls on glass at
    /// the bottom, the source and the session's end in the toolbar, and the hole check. The
    /// page scrolls when it has to: at large text sizes, or with the camera's picture.
    private var page: some View {
        ScrollView {
            VStack(spacing: Space.two) {
                board
                VStack(alignment: .leading, spacing: Space.two) {
                    scoreboard
                    extras
                }
                .padding(.horizontal, Space.two)
            }
            .padding(.bottom, Space.two)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.ground)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: Space.one) {
                // Design B of the card: a solid panel over the page, above the controls.
                if showsCard, variants.card == .b {
                    SeriesCard(card: card, caliber: caliber, title: card.title, solid: true, remove: remove) {
                        withAnimation(.snappy) { showsCard = false }
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if !controlsInAccessory {
                    controls
                }
            }
            .padding(.horizontal, Space.two)
            .padding(.bottom, Space.one)
        }
        .navigationTitle("Skjut")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                // No photo camera while the camera follows the card: it would want the same
                // camera, and the shooter ends the following first.
                SourceMenu(canFollow: !tracking.isActive, hasCamera: Camera.isAvailable,
                           canTakePhoto: Camera.isAvailable && !(tracking.isActive && tracking.source == .camera), watch: watch,
                           chooseMovie: { choose(.movie, files: false) }, chooseMovieFile: { choose(.movie, files: true) },
                           takePhoto: { showsCamera = true }, choosePhoto: { choose(.photo, files: false) },
                           choosePhotoFile: { choose(.photo, files: true) }, trySample: { review = .sample }, demo: demoSource)
                    // Locked while a hole is checked: the check would change under the finger.
                    .disabled(selected != nil)
            }
            // Only while there is a session to end: a greyed-out button as wide as its words
            // would say nothing.
            if recorder.session != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Avsluta session", action: endSession)
                        .accessibilityHint("Nästa serie börjar en ny session. Allt är redan sparat.")
                }
            }
        }
        .alert("Kunde inte spara kortet", isPresented: Bindable(card).saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Det senaste på kortet är inte sparat. Appen försöker igen nästa gång kortet ändras.")
        }
        .sheet(item: $summary) { session in
            SessionSummarySheet(session: session) { summary = nil }
        }
        // One sheet for both, so they never compete: a hole being checked comes first.
        .sheet(item: over) { over in
            switch over {
            case .series:
                SeriesCard(card: card, caliber: caliber, title: card.title, remove: remove) { showsCard = false }
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .navigationTransition(.zoom(sourceID: SeriesCard.transition, in: cardSource))
            case .hole:
                if let selected, card.holes.indices.contains(selected) {
                    HoleCheck(number: selected + 1, shot: card.holes[selected].shot, caliber: caliber) { remove(card.holes[selected].id) }
                        .presentationDetents([.medium, .large])
                        // The board stays in reach above: move the hole and watch the check change.
                        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                }
            }
        }
    }

    /// What is open over the board: the series card (design A) or the check of a hole. The hole
    /// is `selected`, so that tapping another one changes the check rather than opens a new one.
    private enum Over: Identifiable {
        case series
        case hole

        var id: Self { self }
    }

    private var over: Binding<Over?> {
        Binding {
            if selected != nil { return .hole }
            return showsCard && variants.card == .a ? .series : nil
        } set: { over in
            guard over == nil else { return }
            selected = nil
            if variants.card == .a { showsCard = false }
        }
    }

    /// The board, or the drawn target if it can't load. What to do on an empty card is said
    /// on the scoreboard: glass belongs to the controls, not to the target.
    @ViewBuilder private var board: some View {
        if boardFailed {
            ShootTarget(holes: shots.marks(caliber: caliber, live: live, selected: selected), caliber: caliber, onTap: tap)
                .padding(.horizontal, Space.two)
        } else {
            BoardView(sheet: sheet, holes: boardHoles, ids: card.holes.map(\.id), highlight: boardHighlight, spoken: spokenBoard,
                      onTap: tap, onMove: move, onDrop: drop, onRemove: remove, onFailure: { boardFailed = true })
        }
    }

    /// The strip's boxes, flagged where the gauge check or the shooter flagged them.
    private var cells: [StripCell] {
        card.holes.map { hole in
            let score = hole.shot.scored(caliber: caliber)
            return StripCell(value: score.value, innerTen: score.innerTen, checkWithGauge: score.checkWithGauge || hole.flagged,
                             decimal: decimals ? score.decimal : nil)
        }
    }

    private var scoreboard: some View {
        let figures = recorder.sessionFigures(caliber: caliber)
        return ScoreboardView(cells: cells, slots: card.capacity, sessionTotal: figures.total, innerTens: figures.innerTens)
    }

    /// Under the score: the followed shots, and where the card is saved.
    @ViewBuilder private var extras: some View {
        if tracking.isActive {
            TrackingDetails(tracking: tracking, seriesLength: card.capacity)
        }
        if let saved = card.savedIn {
            Label("Sparas som serie \(saved.series) i sessionen \(saved.date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "sv_SE"))))",
                  systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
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
        card.holes.map { BoardHole(centre: $0.shot.point, caliber: caliber, variant: ($0.id + firstShape) % BoardAssets.variants) }
    }

    /// The one mark on the board: a ring round the hole being checked. Values and flags are
    /// read in the strip, the group in Sessioner.
    private var boardHighlight: BoardHighlight? {
        guard let selected, shots.indices.contains(selected) else { return nil }
        return BoardHighlight(centre: shots[selected].point, gauge: gauge(for: caliber) / 2)
    }

    /// "3 skott. Skott 1, 9, högt till höger. Skott 2, 10, inre tia. …"
    private var spokenBoard: String {
        guard !shots.isEmpty else { return "Inga skott" }
        let holes = card.holes.enumerated().map { index, hole in
            shotSentence(hole.shot, caliber: caliber, number: index + 1, flagged: hole.flagged)
        }
        return "\(shots.count) skott. " + holes.joined(separator: ". ")
    }

    /// A tap on a hole checks it; elsewhere it puts a hole in.
    private func tap(_ point: Point) {
        if let near = shots.index(near: point, caliber: caliber) {
            selected = near == selected ? nil : near
            return
        }
        guard recorder.tap(Shot(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10), caliber: caliber, in: context) != nil
        else { return }
        live = card.holes.count - 1
        selected = nil
    }

    /// A hole dragged to `point`: placed by hand now, so its position is exact.
    private func move(_ id: Int, to point: Point) {
        guard let hole = card.holes.first(where: { $0.id == id }) else { return }
        let moved = Shot(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10)
        card.move(id, to: moved)
        if moved.scored(caliber: caliber).value != hole.shot.scored(caliber: caliber).value { valueChanges += 1 }
    }

    /// A dragged hole let go: its new place is saved, once.
    private func drop(_ id: Int) {
        card.drop(id, caliber: caliber, in: context)
    }

    private func remove(_ id: Int) {
        card.remove(id, caliber: caliber, in: context)
        selected = nil
        live = nil
    }

    private func undo() {
        if let last = card.holes.last { remove(last.id) }
    }

    private func flag(_ id: Int) {
        card.toggleFlag(id, in: context)
    }

    /// "Starta serie": a fresh card for the session's next series. "Avsluta serie": the card
    /// stays as it is.
    private func toggleSeries() {
        if recorder.seriesRunning {
            recorder.endSeries()
        } else {
            recorder.startSeries(caliber: caliber, in: context)
        }
        selected = nil
        live = nil
    }

    /// Demo shots in Källa: debug builds only.
    private var demoSource: DemoSource? {
        #if DEBUG
        DemoSource(running: recorder.demoRunning) {
            if recorder.demoRunning {
                recorder.stopDemo()
            } else {
                recorder.startDemo(caliber: caliber, in: context)
            }
            selected = nil
        }
        #else
        nil
        #endif
    }

    /// "Avsluta session": the session ends, saved, and is summed up.
    private func endSession() {
        selected = nil
        summary = recorder.endSession(in: context)
    }

    /// A reviewed photo's holes replace the card, at its calibre, linked to the series they
    /// are saved as. The session under way ends, and so does following: the photo is the card now.
    private func place(_ holes: [Shot], caliber: Caliber, series: Series?) {
        recorder.place(holes, series: series, in: context)
        selected = nil
        live = nil
        caliberChoice = caliber
    }

    /// Reads a recording (the app's own copy) for its shots.
    private func follow(_ url: URL) {
        recorder.follow(url, caliber: caliber)
    }

    private func watch() {
        Task { await recorder.watch(caliber: caliber) }
    }

    /// The followed shots after the first `old` go on the card as they come, each series on a
    /// fresh card at the tracked calibre.
    private func receiveFollowed(after old: Int) {
        if recorder.receiveFollowed(after: old, in: context) {
            selected = nil
            caliberChoice = Caliber(diameter: tracking.caliber)
        }
        live = card.holes.isEmpty ? nil : card.holes.count - 1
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
        .clipShape(.rect(cornerRadius: Radius.inner))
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

#Preview("Skjut") {
    ShootTab(startShots: DemoData.laneNineteen)
        .modelContainer(PreviewData.container)
}

#Preview("Tavla att trycka på") {
    ShootTarget(holes: DemoData.laneNineteen.marks(caliber: 5.6, live: 4), caliber: 5.6) { _ in }
        .padding()
}
