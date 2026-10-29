import SwiftUI
import UIKit

// The board's touches as UIKit recognizers: SwiftUI's gestures have no two-finger pan, no
// way to make a tap wait for a double tap, and no way to keep a drag on the board from
// scrolling the page. Each reports in the view's own points (y down).

/// Lets the board's recognizers work together: one tap waits for a double tap to fail, the
/// pinch, the twist and the two-finger pan run at once, and the page's scrolling waits for the
/// board. A hold begins only where `mayBegin` says, at the point the finger went down.
final class BoardRecognizerRules: NSObject, UIGestureRecognizerDelegate {
    /// Where the finger is, in the view's points: kept for `mayBegin`.
    private let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter?
    var mayBegin: ((CGPoint) -> Bool)?

    init(converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter? = nil) {
        self.converter = converter
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let mayBegin, let converter else { return true }
        return mayBegin(converter.location(in: .local))
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        Self.usesTwoFingers(recognizer) && Self.usesTwoFingers(other)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        (recognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 1 && (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        !(recognizer is UITapGestureRecognizer) && other.view is UIScrollView
    }

    private static func usesTwoFingers(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer is UIPinchGestureRecognizer || recognizer is UIRotationGestureRecognizer
            || (recognizer as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
    }
}

/// A tap, or two in quick succession.
struct BoardTap: UIGestureRecognizerRepresentable {
    var taps = 1
    let action: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules() }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer()
        tap.numberOfTapsRequired = taps
        tap.delegate = context.coordinator
        return tap
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        if recognizer.state == .ended { action(context.converter.localLocation) }
    }
}

/// A finger held still for 0.3 s where `mayBegin` allows it, then moved: `began` gets where it
/// was held, `moved` where it is now.
struct BoardHold: UIGestureRecognizerRepresentable {
    let mayBegin: (CGPoint) -> Bool
    let began: (CGPoint) -> Void
    let moved: (CGPoint) -> Void
    let ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules(converter: converter) }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.3
        context.coordinator.mayBegin = mayBegin
        hold.delegate = context.coordinator
        return hold
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        context.coordinator.mayBegin = mayBegin
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: began(context.converter.localLocation)
        case .changed: moved(context.converter.localLocation)
        case .ended, .cancelled, .failed: ended()
        default: return
        }
    }
}

/// A drag with one finger or with two: `moved` gets how far it went since the last call,
/// `ended` how fast the fingers were going as they let go, points a second.
struct BoardDrag: UIGestureRecognizerRepresentable {
    var fingers = 1
    let began: () -> Void
    let moved: (CGSize) -> Void
    let ended: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = fingers
        pan.maximumNumberOfTouches = fingers
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let step = context.converter.localTranslation ?? .zero
        switch recognizer.state {
        case .began:
            began()
            moved(CGSize(width: step.x, height: step.y))
        case .changed:
            moved(CGSize(width: step.x, height: step.y))
        case .ended:
            ended(context.converter.localVelocity ?? .zero)
        case .cancelled, .failed:
            ended(.zero)
        default:
            return
        }
        recognizer.setTranslation(.zero, in: recognizer.view)
    }
}

/// Two fingers pinching: how much they spread since the last call, and where they are.
struct BoardPinch: UIGestureRecognizerRepresentable {
    let began: () -> Void
    let changed: (Double, CGPoint) -> Void
    let ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules() }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.delegate = context.coordinator
        return pinch
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            began()
            changed(recognizer.scale, context.converter.localLocation)
        case .changed:
            changed(recognizer.scale, context.converter.localLocation)
        case .ended, .cancelled, .failed:
            ended()
        default:
            return
        }
        recognizer.scale = 1
    }
}

/// Two fingers turning: how far since the last call, radians clockwise, and as they let go how
/// fast, radians a second.
struct BoardTwist: UIGestureRecognizerRepresentable {
    let began: () -> Void
    let changed: (Double) -> Void
    let ended: (Double) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules() }

    func makeUIGestureRecognizer(context: Context) -> UIRotationGestureRecognizer {
        let twist = UIRotationGestureRecognizer()
        twist.delegate = context.coordinator
        return twist
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIRotationGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            began()
            changed(recognizer.rotation)
        case .changed:
            changed(recognizer.rotation)
        case .ended:
            ended(recognizer.velocity)
        case .cancelled, .failed:
            ended(0)
        default:
            return
        }
        recognizer.rotation = 0
    }
}
