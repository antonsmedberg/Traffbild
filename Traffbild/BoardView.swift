import CoreMotion
import RealityKit
import SwiftUI
import TraffbildBoard
import TraffbildCore
import UIKit

/// The board's scene once it has loaded, and what it should show until then. The scene is
/// made for one card: another card gets a scene of its own, which takes the old one's place
/// on the stage only once its card is drawn, so the board never stands empty.
@MainActor
@Observable
final class BoardModel {
    private(set) var scene: BoardScene?
    /// The assets or the scene could not be made: the tab shows the drawn target instead.
    private(set) var failed = false
    /// Holds the scene on show: added to the view once, its child swapped for a new card.
    @ObservationIgnored let stage = Entity()
    @ObservationIgnored var viewSize = CGSize(width: 1, height: 1) {
        didSet { scene?.viewSize = viewSize }
    }
    @ObservationIgnored private var wanted: [BoardHole]?
    @ObservationIgnored private var highlight: BoardHighlight?
    /// The card last asked for: a scene made for an older one is dropped.
    @ObservationIgnored private var sheet: BoardSheet?
    @ObservationIgnored private var frames: EventSubscription?

    /// The board went away: no more frames to follow, nothing more to draw.
    isolated deinit {
        frames?.cancel()
        scene?.stop()
        if leans { PhoneMotion.stop() }
    }

    /// Puts the stage in the view, follows its frames, and shows `sheet` once its card shows
    /// `holes`, or whatever was asked for since: until then the view keeps its placeholder.
    func start(in content: inout RealityViewCameraContent, sheet: BoardSheet, showing holes: [BoardHole], highlight: BoardHighlight?) async {
        if wanted == nil {
            wanted = holes
            self.highlight = highlight
        }
        content.add(stage)
        frames = content.subscribe(to: SceneEvents.Update.self, on: nil, componentType: nil) { [weak self] event in
            self?.advance(by: event.deltaTime)
        }
        await change(to: sheet)
    }

    /// Makes the scene for `sheet` and puts it on the stage once its card is drawn, where the
    /// old card was and as it was turned; the old card stays until then.
    func change(to sheet: BoardSheet) async {
        guard sheet != self.sheet else { return }
        self.sheet = sheet
        do {
            guard let directory = Bundle.main.url(forResource: "Board", withExtension: nil) else {
                throw BoardAssets.LoadError.missing("the Board folder")
            }
            let assets = try await BoardAssets.load(from: directory, sheet: sheet)
            let next = try await BoardScene(assets: assets, highlightColour: UIColor(Ink.region).cgColor)
            guard self.sheet == sheet else { return }
            next.viewSize = viewSize
            next.spring = reducesMotion ? .reduced : .standard
            if let wanted { next.show(wanted) }
            next.highlight = highlight
            await next.drawn()
            guard self.sheet == sheet else {
                next.stop()
                return
            }
            if let old = scene {
                next.takeOver(from: old)
                old.stop()
            }
            stage.children.removeAll()
            stage.addChild(next.root)
            scene = next
            // Holes changed or checked while it was drawn reach it now.
            if let wanted { next.show(wanted) }
            next.highlight = highlight
        } catch {
            // A card no longer asked for leaves the board as it is.
            if self.sheet == sheet { failed = true }
        }
    }

    func show(_ holes: [BoardHole], highlight: BoardHighlight?) {
        wanted = holes
        self.highlight = highlight
        scene?.show(holes)
        scene?.highlight = highlight
    }

    // MARK: The phone's lean

    /// Whether the card leans with the phone: on screen, the app in front, Reduce Motion off.
    @ObservationIgnored var leans = false {
        didSet {
            guard leans != oldValue else { return }
            if leans { PhoneMotion.start() } else { PhoneMotion.stop() }
        }
    }
    /// A hole is lifted: the card keeps still under the finger.
    @ObservationIgnored var liftsHole = false
    @ObservationIgnored private var parallax = BoardParallax()

    /// One frame: the lean follows the phone unless a finger is on the card, and the card
    /// springs on.
    private func advance(by seconds: Double) {
        guard let scene else { return }
        let still = gestures > 0 || liftsHole
        parallax.advance(gravity: leans && !still ? PhoneMotion.gravity : nil, by: seconds)
        scene.lean = parallax.lean
        scene.advance(by: seconds)
    }

    // MARK: The card in the fingers

    /// Counts each time the fingers push the card past one of its soft limits: a light tap each.
    private(set) var limitHits = 0
    /// With Reduce Motion the card springs back quicker, never past where it rests, and a
    /// flick sends it nowhere.
    @ObservationIgnored var reducesMotion = false {
        didSet { scene?.spring = reducesMotion ? .reduced : .standard }
    }
    @ObservationIgnored private var handling: BoardHandling?
    /// The fingers' gestures under way: two-finger ones run together, and the card is let go
    /// when the last one ends.
    @ObservationIgnored private var gestures = 0
    @ObservationIgnored private var givingWay = false

    /// A gesture began: the fingers pick up the card where it is shown.
    func grab() {
        guard let scene else { return }
        if handling == nil { handling = BoardHandling(holding: scene.motion.pose) }
        gestures += 1
    }

    /// The fingers moved the card: it is drawn where they have it.
    func handle(_ change: (inout BoardHandling) -> Void) {
        guard var handling, let scene else { return }
        change(&handling)
        self.handling = handling
        scene.hold(handling.shown)
        if handling.isGivingWay != givingWay {
            givingWay = handling.isGivingWay
            if givingWay { limitHits += 1 }
        }
    }

    /// A gesture ended; once the last has, the card springs to rest: straight, at its zoom and
    /// slide within their limits, carried on a little by a flick.
    func letGo(velocity: SIMD8<Double> = .zero) {
        gestures = max(0, gestures - 1)
        guard gestures == 0, let handling, let scene else { return }
        self.handling = nil
        givingWay = false
        scene.target = handling.rest
        scene.release(velocity: reducesMotion ? .zero : velocity)
    }

    /// Straight and whole again: a double tap, or the button.
    func straighten() {
        guard handling == nil else { return }
        scene?.target = .straight
    }
}

/// The app's one motion manager (Core Motion wants no more), read once a frame while the board
/// is on screen. A phone without the sensors, and the simulator, give no gravity.
@MainActor
enum PhoneMotion {
    private static let manager = CMMotionManager()

    static func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates()
    }

    static func stop() {
        manager.stopDeviceMotionUpdates()
    }

    /// Gravity in the phone's axes, g: nil before the first reading.
    static var gravity: SIMD3<Double>? {
        manager.deviceMotion.map { SIMD3($0.gravity.x, $0.gravity.y, $0.gravity.z) }
    }
}

/// The target as a card you can hold: straight like a print, tilted with one finger, twisted,
/// slid and zoomed with two. Past its soft limits it gives way, and let go it springs back
/// straight, keeping its zoom; a double tap sets it straight and whole. It leans a few degrees
/// with the phone, unless Reduce Motion is on. Tap the card to add a hole or to check one;
/// hold a hole a moment to lift it, then drag it where it goes. The hole being checked, or
/// lifted, is ringed. With VoiceOver each hole has actions to check it and to take it away. A
/// new `sheet` takes the old card's place once it is drawn.
struct BoardView: View {
    let sheet: BoardSheet
    let holes: [BoardHole]
    /// Each hole's id, in the order of `holes`: a lifted hole is followed by it.
    let ids: [Int]
    let highlight: BoardHighlight?
    /// "3 skott: 1 är en 9 kl 2, …": the holes read aloud.
    let spoken: String
    /// A card point tapped: on a hole, that hole's centre.
    let onTap: (Point) -> Void
    /// A hole, by its id, carried to a card point: every step of the finger.
    let onMove: (Int, Point) -> Void
    /// The carried hole, by its id, let go where it was last carried.
    let onDrop: (Int) -> Void
    /// A hole, by its id, taken away (a VoiceOver action; by touch, from the check).
    let onRemove: (Int) -> Void
    let onFailure: () -> Void
    @State private var model = BoardModel()
    /// The hole lifted by a hold, until the finger lets go.
    @State private var lift: Lift?
    @State private var onScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// A lifted hole, and where it sits from the finger on the card, mm: it moves with the
    /// finger without jumping under it.
    struct Lift: Equatable {
        let id: Int
        let offset: SIMD2<Double>
    }

    /// Within this many points of a hole a tap takes that hole rather than adding one beside
    /// it; a fingertip is wider than a .22's hole on the card.
    static let tapReach = 11.0
    /// Within this many points a hold lifts a hole: nothing else is held for.
    static let holdReach = 22.0

    // In parts, the gestures' closures in methods: as one expression the body can't be
    // type-checked in time.
    var body: some View {
        framed
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tavla")
            .accessibilityValue(spoken)
            .accessibilityHint("Tryck där ett hål sitter för att lägga till det. Håll på ett hål och dra för att flytta det. Dra med ett finger för att luta tavlan.")
            .accessibilityAddTraits(.allowsDirectInteraction)
            .accessibilityAction(named: "Räta upp tavlan") { model.straighten() }
            .accessibilityActions {
                ForEach(holes.indices, id: \.self) { index in
                    Button("Kontrollera skott \(index + 1)") { onTap(holes[index].centre) }
                    Button("Ta bort skott \(index + 1)") { onRemove(ids[index]) }
                }
            }
    }

    /// The handled scene, square, with its straighten button, its taps of the phone, and what
    /// it follows: the card, a failure, a lifted hole taken away.
    private var framed: some View {
        handled
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                if let scene = model.scene, !scene.isStraight {
                    IconButton(title: "Räta upp tavlan", symbol: "arrow.counterclockwise") { model.straighten() }
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(12)
                }
            }
            .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: model.limitHits)
            .sensoryFeedback(trigger: lift?.id, Self.liftFeedback)
            .onChange(of: sheet) { _, sheet in
                Task { await model.change(to: sheet) }
            }
            .onChange(of: model.failed || model.scene?.failure != nil) { _, failed in
                if failed { onFailure() }
            }
            // The lifted hole was taken away (by Ångra or a new card): it is let go.
            .onChange(of: ids) { _, ids in
                if let lift, !ids.contains(lift.id) { self.lift = nil }
            }
            .onChange(of: lift) { _, lift in model.liftsHole = lift != nil }
            // The card leans with the phone only while it is seen and motion is welcome.
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
            .onChange(of: onScreen && !reduceMotion && scenePhase == .active, initial: true) { _, leans in model.leans = leans }
            .onChange(of: reduceMotion, initial: true) { _, reduce in model.reducesMotion = reduce }
    }

    /// A firm tap as a hole lifts, a light one as it is put down.
    private static func liftFeedback(_ old: Int?, _ new: Int?) -> SensoryFeedback? {
        if new != nil { return .impact(weight: .medium) }
        return old != nil ? .impact(weight: .light) : nil
    }

    private var scene: some View {
        RealityView { content in
            content.camera = .virtual
            await model.start(in: &content, sheet: sheet, showing: holes, highlight: ring)
        } update: { _ in
            model.show(holes, highlight: ring)
        } placeholder: {
            Ink.backdrop
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.viewSize = $0 }
    }

    /// The scene with the fingers' gestures: tap, double tap and hold for holes and straightening,
    /// one finger to tilt, two to slide, pinch and twist.
    private var handled: some View {
        scene
            .gesture(BoardTap(action: tap))
            .gesture(BoardTap(taps: 2, action: straighten))
            .gesture(BoardHold(mayBegin: canLift, began: liftHole, moved: carry, ended: drop))
            .gesture(BoardDrag(began: model.grab, moved: tilt, ended: flick))
            .gesture(BoardDrag(fingers: 2, began: model.grab, moved: slide, ended: letGo))
            .gesture(BoardPinch(began: model.grab, changed: zoom, ended: release))
            .gesture(BoardTwist(began: model.grab, changed: twist, ended: spin))
    }

    private func straighten(_ location: CGPoint) { model.straighten() }
    private func canLift(_ location: CGPoint) -> Bool { hole(near: location, within: Self.holdReach) != nil }
    private func drop() {
        if let lift { onDrop(lift.id) }
        lift = nil
    }
    private func tilt(_ step: CGSize) { model.handle { $0.tilt(by: step) } }
    private func flick(_ speed: CGPoint) { model.letGo(velocity: BoardHandling.velocity(tilt: speed, twist: 0)) }
    private func slide(_ step: CGSize) { model.handle { $0.slide(by: step, in: model.viewSize) } }
    private func letGo(_ speed: CGPoint) { model.letGo() }
    private func release() { model.letGo() }
    private func zoom(_ scale: Double, about location: CGPoint) { model.handle { $0.zoom(by: scale, about: location, in: model.viewSize) } }
    private func twist(_ angle: Double) { model.handle { $0.twist(by: angle) } }
    private func spin(_ speed: Double) { model.letGo(velocity: BoardHandling.velocity(tilt: .zero, twist: speed)) }

    /// The ring: round the hole being checked, or else round the lifted one.
    private var ring: BoardHighlight? {
        if let highlight { return highlight }
        guard let lift, let index = ids.firstIndex(of: lift.id), holes.indices.contains(index) else { return nil }
        return BoardHighlight(centre: holes[index].centre, gauge: gauge(for: holes[index].caliber) / 2)
    }

    /// The card point under a point in the view, if it is on the card (not in a cut corner).
    private func cardPoint(_ location: CGPoint) -> Point? {
        guard let point = model.scene?.pose.cardPoint(at: location, in: model.viewSize), sheet.contains(point) else { return nil }
        return point
    }

    /// The hole nearest `location`, by its index, if it is within `reach` points of it or the
    /// touch is on its gauge with 1.5 mm to spare.
    private func hole(near location: CGPoint, within reach: Double) -> Int? {
        guard let pose = model.scene?.pose else { return nil }
        let card = cardPoint(location)
        let near = holes.indices.compactMap { index -> (index: Int, distance: Double)? in
            guard let shown = pose.viewPoint(of: holes[index].centre, in: model.viewSize) else { return nil }
            let distance = hypot(shown.x - location.x, shown.y - location.y)
            let onGauge = card.map { hypot($0.x - holes[index].centre.x, $0.y - holes[index].centre.y) <= gauge(for: holes[index].caliber) / 2 + 1.5 } ?? false
            return distance <= reach || onGauge ? (index, distance) : nil
        }
        return near.min { $0.distance < $1.distance }?.index
    }

    private func tap(_ location: CGPoint) {
        if let index = hole(near: location, within: Self.tapReach) {
            onTap(holes[index].centre)
        } else if let point = cardPoint(location) {
            onTap(point)
        }
    }

    private func liftHole(at location: CGPoint) {
        guard let index = hole(near: location, within: Self.holdReach), let point = cardPoint(location) else { return }
        lift = Lift(id: ids[index], offset: SIMD2(holes[index].centre.x - point.x, holes[index].centre.y - point.y))
    }

    private func carry(to location: CGPoint) {
        guard let lift, ids.contains(lift.id), let point = cardPoint(location) else { return }
        onMove(lift.id, Point(x: point.x + lift.offset.x, y: point.y + lift.offset.y))
    }
}

#Preview("Tavla med hål") {
    BoardView(sheet: .gesab, holes: [BoardHole(centre: Point(x: -20.1, y: 18.56), caliber: 5.6, variant: 0),
                      BoardHole(centre: Point(x: 0.33, y: 16.17), caliber: 5.6, variant: 1),
                      BoardHole(centre: Point(x: -60.26, y: -16.48), caliber: 5.6, variant: 2)],
              ids: [0, 1, 2], highlight: BoardHighlight(centre: Point(x: -60.26, y: -16.48), gauge: 2.8),
              spoken: "3 skott", onTap: { _ in }, onMove: { _, _ in }, onDrop: { _ in }, onRemove: { _ in }, onFailure: {})
}
