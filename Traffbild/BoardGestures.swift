import SwiftUI
import UIKit

// The board's touches as UIKit recognizers: SwiftUI's gestures have no two-finger pan, no
// way to make a tap wait for a double tap, and no way to keep a drag on the board from
// scrolling the page. Each reports in the view's own points (y down).

/// Lets the board's recognizers work together: one tap waits for a double tap to fail, the
/// pinch and the two-finger pan run at once, and the page's scrolling waits for the board.
final class BoardRecognizerRules: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        Self.usesTwoFingers(recognizer) && Self.usesTwoFingers(other)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        (recognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 1 && (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        (recognizer is UIPanGestureRecognizer || recognizer is UIPinchGestureRecognizer) && other.view is UIScrollView
    }

    private static func usesTwoFingers(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer is UIPinchGestureRecognizer || (recognizer as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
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

/// A finger held still on one spot.
struct BoardPress: UIGestureRecognizerRepresentable {
    let action: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.45
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.state == .began { action(context.converter.localLocation) }
    }
}

/// A drag with one finger or with two: `began` gets where the finger first touched, `moved`
/// where it is now and how far it went since the last call.
struct BoardDrag: UIGestureRecognizerRepresentable {
    var fingers = 1
    var began: (CGPoint) -> Void = { _ in }
    let moved: (CGPoint, CGSize) -> Void
    var ended: () -> Void = {}

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = fingers
        pan.maximumNumberOfTouches = fingers
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let location = context.converter.localLocation
        let step = context.converter.localTranslation ?? .zero
        switch recognizer.state {
        case .began:
            began(CGPoint(x: location.x - step.x, y: location.y - step.y))
            moved(location, CGSize(width: step.x, height: step.y))
        case .changed:
            moved(location, CGSize(width: step.x, height: step.y))
        case .ended, .cancelled, .failed:
            ended()
        default:
            return
        }
        recognizer.setTranslation(.zero, in: recognizer.view)
    }
}

/// Two fingers pinching: how much they spread since the last call, and where they are.
struct BoardPinch: UIGestureRecognizerRepresentable {
    let action: (Double, CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> BoardRecognizerRules { BoardRecognizerRules() }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.delegate = context.coordinator
        return pinch
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        action(recognizer.scale, context.converter.localLocation)
        recognizer.scale = 1
    }
}
