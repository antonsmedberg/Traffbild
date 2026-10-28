import RealityKit
import SwiftUI
import TraffbildBoard
import TraffbildCore
import UIKit

/// The board's scene once it has loaded, and what it should show until then.
@MainActor
@Observable
final class BoardModel {
    private(set) var scene: BoardScene?
    /// The assets or the scene could not be made: the tab shows the drawn target instead.
    private(set) var failed = false
    @ObservationIgnored var viewSize = CGSize(width: 1, height: 1) {
        didSet { scene?.viewSize = viewSize }
    }
    @ObservationIgnored private var wanted: (holes: [BoardHole], marks: BoardMarks)?
    @ObservationIgnored private var frames: EventSubscription?

    /// The board went away: no more frames to follow, nothing more to draw.
    isolated deinit {
        frames?.cancel()
        scene?.stop()
    }

    /// Makes the scene and adds it once its card shows `holes` and `marks`, or whatever was
    /// asked for since: until then the view keeps its placeholder.
    func load(into content: inout RealityViewCameraContent, showing holes: [BoardHole], marks: BoardMarks) async {
        if wanted == nil { wanted = (holes, marks) }
        do {
            guard let directory = Bundle.main.url(forResource: "Board", withExtension: nil) else {
                throw BoardAssets.LoadError.missing("the Board folder")
            }
            let assets = try await BoardAssets.load(from: directory)
            let scene = try await BoardScene(assets: assets, palette: .app)
            scene.viewSize = viewSize
            // From here on `show` reaches the scene, and `drawn` waits for that too.
            self.scene = scene
            if let wanted { scene.show(wanted.holes, marks: wanted.marks) }
            await scene.drawn()
            content.add(scene.root)
            frames = content.subscribe(to: SceneEvents.Update.self, on: nil, componentType: nil) { event in
                scene.advance(by: event.deltaTime)
            }
        } catch {
            failed = true
        }
    }

    func show(_ holes: [BoardHole], marks: BoardMarks) {
        wanted = (holes, marks)
        scene?.show(holes, marks: marks)
    }
}

extension BoardPalette {
    /// The marks in the app's ink: range-flag red for the live shot, the region blue, the
    /// centre's orange and the doubt amber, as on the drawn target.
    static let app = BoardPalette(live: UIColor(Palette.fire).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor,
                                  region: UIColor(Ink.region).cgColor, centre: UIColor(Ink.centre).cgColor, doubt: UIColor(Ink.doubt).cgColor)
}

/// The target as a card you can hold: straight like a print, tilted with one finger, moved
/// with two and zoomed with a pinch; a double tap sets it straight again. Tap the card to
/// add a hole or to check one, drag a hole to move it, hold a finger on it to remove it.
/// With VoiceOver each hole has an action that checks it.
struct BoardView: View {
    let holes: [BoardHole]
    /// Each hole's id, in the order of `holes`: a drag follows its hole by it.
    let ids: [Int]
    let marks: BoardMarks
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
            await model.load(into: &content, showing: holes, marks: marks)
        } update: { _ in
            model.show(holes, marks: marks)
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

    /// The card point under a point in the view, if it is on the card.
    private func cardPoint(_ location: CGPoint) -> Point? {
        guard let point = model.scene?.pose.cardPoint(at: location, in: model.viewSize),
              BoardPrint.cardRect.contains(CGPoint(x: point.x, y: point.y))
        else { return nil }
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
    BoardView(holes: [BoardHole(centre: Point(x: -20.1, y: 18.56), caliber: 5.6, variant: 0),
                      BoardHole(centre: Point(x: 0.33, y: 16.17), caliber: 5.6, variant: 1),
                      BoardHole(centre: Point(x: -60.26, y: -16.48), caliber: 5.6, variant: 2)],
              ids: [0, 1, 2], marks: BoardMarks(rings: [.init(centre: Point(x: -60.26, y: -16.48), gauge: 2.8, style: .live)]),
              spoken: "3 skott", holeAt: { _ in nil }, onTap: { _ in }, onMove: { _, _ in }, onRemove: { _ in }, onFailure: {})
        .padding()
}
