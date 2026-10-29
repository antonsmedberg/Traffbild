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
            self?.scene?.advance(by: event.deltaTime)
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
            if let wanted { next.show(wanted) }
            next.highlight = highlight
            await next.drawn()
            guard self.sheet == sheet else {
                next.stop()
                return
            }
            if let old = scene {
                next.target = old.target
                next.settle()
                old.stop()
            }
            stage.children.removeAll()
            stage.addChild(next.root)
            scene = next
            // Holes changed while it was drawn reach it now.
            if let wanted { next.show(wanted) }
        } catch {
            failed = true
        }
    }

    func show(_ holes: [BoardHole], highlight: BoardHighlight?) {
        wanted = holes
        self.highlight = highlight
        scene?.show(holes)
        scene?.highlight = highlight
    }
}

/// The target as a card you can hold: straight like a print, tilted with one finger, moved
/// with two and zoomed with a pinch; a double tap sets it straight again. Tap the card to
/// add a hole or to check one, drag a hole to move it, hold a finger on it to remove it.
/// The hole being checked is ringed. With VoiceOver each hole has an action that checks it.
/// A new `sheet` takes the old card's place once it is drawn.
struct BoardView: View {
    let sheet: BoardSheet
    let holes: [BoardHole]
    /// Each hole's id, in the order of `holes`: a drag follows its hole by it.
    let ids: [Int]
    let highlight: BoardHighlight?
    /// "3 skott: 1 är en 9 kl 2, …": the holes read aloud.
    let spoken: String
    /// The id of the hole a touch at this card point lands on, if any.
    let holeAt: (Point) -> Int?
    let onTap: (Point) -> Void
    /// A hole, by its id, dragged to a card point.
    let onMove: (Int, Point) -> Void
    /// A hole, by its id, held down to take it away.
    let onRemove: (Int) -> Void
    let onFailure: () -> Void
    @State private var model = BoardModel()
    /// The hole being dragged, by its id; nil once it is gone.
    @State private var dragged: Int?
    /// The drag began on a hole: it moves that hole, and never tilts the card.
    @State private var draggingHole = false

    /// One finger across the whole view tilts the card 80 degrees: from one limit to the other.
    private var tiltPerPoint: Double { 2 * BoardPose.maxTilt / max(1, model.viewSize.width) }

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            await model.start(in: &content, sheet: sheet, showing: holes, highlight: highlight)
        } update: { _ in
            model.show(holes, highlight: highlight)
        } placeholder: {
            Ink.backdrop
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { model.viewSize = $0 }
        .gesture(BoardTap(action: tap))
        .gesture(BoardTap(taps: 2) { _ in model.scene?.target = .straight })
        .gesture(BoardPress(action: press))
        .gesture(BoardDrag(began: dragBegan, moved: drag, ended: {
            dragged = nil
            draggingHole = false
        }))
        .gesture(BoardDrag(fingers: 2) { _, step in
            guard let scene = model.scene else { return }
            scene.target = scene.target.panned(by: step, in: model.viewSize)
        })
        .gesture(BoardPinch { scale, location in
            guard let scene = model.scene else { return }
            scene.target = scene.target.zoomed(by: scale, about: location, in: model.viewSize)
        })
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            if let scene = model.scene, !scene.isStraight {
                IconButton(title: "Räta upp tavlan", symbol: "arrow.counterclockwise") { scene.target = .straight }
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.55), in: Circle())
                    .padding(8)
            }
        }
        .onChange(of: sheet) { _, sheet in
            Task { await model.change(to: sheet) }
        }
        .onChange(of: model.failed || model.scene?.failure != nil) { _, failed in
            if failed { onFailure() }
        }
        // The dragged hole was taken away (in the check, by Ångra or a new card): the drag ends.
        .onChange(of: ids) { _, ids in
            if let dragged, !ids.contains(dragged) { self.dragged = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tavla")
        .accessibilityValue(spoken)
        .accessibilityHint("Tryck där ett hål sitter för att lägga till det. Dra med ett finger för att luta tavlan.")
        .accessibilityAddTraits(.allowsDirectInteraction)
        .accessibilityAction(named: "Räta upp tavlan") { model.scene?.target = .straight }
        .accessibilityActions {
            ForEach(holes.indices, id: \.self) { index in
                Button("Kontrollera skott \(index + 1)") { onTap(holes[index].centre) }
            }
        }
    }

    /// The card point under a point in the view, if it is on the card (not in a cut corner).
    private func cardPoint(_ location: CGPoint) -> Point? {
        guard let point = model.scene?.pose.cardPoint(at: location, in: model.viewSize), sheet.contains(point) else { return nil }
        return point
    }

    private func tap(_ location: CGPoint) {
        if let point = cardPoint(location) { onTap(point) }
    }

    private func press(_ location: CGPoint) {
        if let point = cardPoint(location), let id = holeAt(point) { onRemove(id) }
    }

    private func dragBegan(_ location: CGPoint) {
        dragged = cardPoint(location).flatMap(holeAt)
        draggingHole = dragged != nil
    }

    private func drag(to location: CGPoint, by step: CGSize) {
        guard let scene = model.scene else { return }
        if draggingHole {
            if let dragged, ids.contains(dragged), let point = cardPoint(location) { onMove(dragged, point) }
        } else {
            scene.target.yaw += step.width * tiltPerPoint
            scene.target.pitch += step.height * tiltPerPoint
        }
    }
}

#Preview("Tavla med hål") {
    BoardView(sheet: .gesab, holes: [BoardHole(centre: Point(x: -20.1, y: 18.56), caliber: 5.6, variant: 0),
                      BoardHole(centre: Point(x: 0.33, y: 16.17), caliber: 5.6, variant: 1),
                      BoardHole(centre: Point(x: -60.26, y: -16.48), caliber: 5.6, variant: 2)],
              ids: [0, 1, 2], highlight: BoardHighlight(centre: Point(x: -60.26, y: -16.48), gauge: 2.8),
              spoken: "3 skott", holeAt: { _ in nil }, onTap: { _ in }, onMove: { _, _ in }, onRemove: { _ in }, onFailure: {})
        .padding()
}
