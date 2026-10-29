// How the card gives way past its soft limits, springs back once let go, and leans a little
// with the phone.

import CoreGraphics
import Foundation
import simd
import Testing
import TraffbildCore
@testable import TraffbildBoard

@Suite("The board's give and spring")
struct BoardMotionTests {
    let view = CGSize(width: 390, height: 390)
    let degree = Double.pi / 180

    @Test("the rubber band leaves a value inside its range alone, gives way ever less past it, never by its reach, and undoes")
    func rubberBand() {
        let range = -1.0...1.0
        for x in stride(from: -1.0, through: 1.0, by: 0.25) {
            #expect(rubberBanded(x, in: range, reach: 0.5) == x)
        }
        var last = 1.0
        for x in stride(from: 1.1, through: 100, by: 0.7) {
            let y = rubberBanded(x, in: range, reach: 0.5)
            #expect(y > last && y < 1.5, "\(x) gave \(y)")
            #expect(abs(unbanded(y, in: range, reach: 0.5) - x) < 1e-6 * x, "\(y) undid to \(unbanded(y, in: range, reach: 0.5)), not \(x)")
            last = y
        }
        // Right at the end it moves at 0.55 of the finger, so the give is felt at once.
        #expect(abs((rubberBanded(1 + 1e-7, in: range, reach: 0.5) - 1) / 1e-7 - 0.55) < 1e-4)
        #expect(rubberBanded(-3, in: range, reach: 0.5) == -rubberBanded(3, in: range, reach: 0.5))
    }

    @Test("a drag tilts the card freely to 25 degrees, then it gives way, never past 35; let go, it rests straight")
    func tilt() {
        var handling = BoardHandling(holding: .straight)
        handling.tilt(by: CGSize(width: 100, height: 0))
        #expect(abs(handling.shown.yaw - 18 * degree) < 1e-9 && !handling.isGivingWay)
        handling.tilt(by: CGSize(width: 5000, height: -5000))
        #expect(handling.isGivingWay)
        #expect(handling.shown.yaw > 25 * degree && handling.shown.yaw < 35 * degree)
        #expect(handling.shown.pitch < -25 * degree && handling.shown.pitch > -35 * degree)
        #expect(handling.rest == .straight)
    }

    @Test("a twist turns the card freely to 15 degrees and never past 20; let go, it rests straight")
    func twist() {
        var handling = BoardHandling(holding: .straight)
        handling.twist(by: 10 * degree)
        #expect(abs(handling.shown.roll + 10 * degree) < 1e-9 && !handling.isGivingWay)
        handling.twist(by: 300 * degree)
        #expect(handling.isGivingWay)
        #expect(handling.shown.roll < -15 * degree && handling.shown.roll > -20 * degree)
        #expect(handling.rest.roll == 0)
    }

    @Test("a pinch zooms about the fingers, gives way past 1 and 8 by at most a quarter, and rests within them")
    func zoom() throws {
        let fingers = CGPoint(x: 300, y: 120)
        var handling = BoardHandling(holding: .straight)
        let held = try #require(handling.shown.cardPoint(at: fingers, in: view))
        handling.zoom(by: 3, about: fingers, in: view)
        #expect(abs(handling.shown.zoom - 3) < 1e-9 && !handling.isGivingWay)
        let after = try #require(handling.shown.cardPoint(at: fingers, in: view))
        #expect(hypot(after.x - held.x, after.y - held.y) < 1e-6)
        handling.zoom(by: 50, about: fingers, in: view)
        #expect(handling.isGivingWay)
        #expect(handling.shown.zoom > 8 && handling.shown.zoom < 10)
        #expect(handling.rest.zoom == 8)
        var out = BoardHandling(holding: .straight)
        out.zoom(by: 0.01, about: CGPoint(x: 195, y: 195), in: view)
        #expect(out.shown.zoom < 1 && out.shown.zoom > 0.8 && out.rest.zoom == 1)
    }

    @Test("picked up while it still gives way, the card stays where it is shown")
    func pickUp() {
        var handling = BoardHandling(holding: .straight)
        handling.tilt(by: CGSize(width: 1000, height: 300))
        handling.twist(by: -0.5)
        handling.zoom(by: 20, about: CGPoint(x: 195, y: 195), in: view)
        let shown = handling.shown
        let again = BoardHandling(holding: shown).shown
        #expect(abs(again.yaw - shown.yaw) < 1e-9 && abs(again.pitch - shown.pitch) < 1e-9 && abs(again.roll - shown.roll) < 1e-9)
        #expect(abs(again.zoom - shown.zoom) < 1e-9 && simd_length(again.pan - shown.pan) < 1e-9)
    }

    @Test("let go, the spring brings the card to rest within 1.5 s, swinging a little past it; with Reduce Motion never past it",
          arguments: [BoardSpring.standard, .reduced])
    func spring(spring: BoardSpring) {
        let rest = BoardPose(zoom: 8, pan: SIMD2(0.01, -0.02))
        var motion = BoardMotion(pose: BoardPose(pitch: 0.4, yaw: -0.3, roll: 0.2, zoom: 9, pan: SIMD2(0.01, -0.02)))
        var furthest = 0.0
        for _ in 0..<90 {
            motion.advance(toward: rest, by: 1.0 / 60, spring: spring)
            furthest = min(furthest, motion.pose.pitch)
        }
        #expect(motion.pose == rest && motion.velocity == .zero, "\(spring): \(motion.pose) after 1.5 s")
        if spring == .reduced {
            #expect(furthest > -1e-6, "swung \(furthest) past")
        } else {
            #expect(furthest < 0 && furthest > -0.02, "swung \(furthest) past")
        }
    }

    @Test("a slow frame does not throw the spring")
    func slowFrame() {
        var motion = BoardMotion(pose: BoardPose(pitch: 0.4))
        motion.advance(toward: .straight, by: 2, spring: .standard)
        #expect(abs(motion.pose.pitch) < 0.4)
    }

    @Test("a flick sends the card on a few degrees at most")
    func flick() {
        let velocity = BoardHandling.velocity(tilt: CGPoint(x: 5000, y: -5000), twist: 40)
        #expect(velocity[0] == -BoardHandling.flick && velocity[1] == BoardHandling.flick && velocity[2] == -BoardHandling.flick)
        let gentle = BoardHandling.velocity(tilt: CGPoint(x: 100, y: 0), twist: 0)
        #expect(abs(gentle[1] - 100 * BoardHandling.tiltPerPoint) < 1e-12)
    }

    @Test("the phone's tilt leans the card at most 3 degrees, a phone held still lets it settle straight, and off it fades")
    func parallax() {
        var parallax = BoardParallax()
        // Held at about 34 degrees from upright.
        let held = SIMD3(0.0, -cos(0.6), -sin(0.6))
        for _ in 0..<60 { parallax.advance(gravity: held, by: 1.0 / 60) }
        #expect(simd_length(parallax.lean) < 1e-9)
        // Rolled 20 degrees to the side.
        let rolled = SIMD3(sin(20 * degree), -cos(0.6) * cos(20 * degree), -sin(0.6) * cos(20 * degree))
        var most = 0.0
        for _ in 0..<30 {
            parallax.advance(gravity: rolled, by: 1.0 / 60)
            most = max(most, abs(parallax.lean.y))
        }
        #expect(most > 2 * degree && most <= BoardParallax.limit + 1e-12, "leaned \(most / degree) degrees")
        for _ in 0..<(6 * 60) { parallax.advance(gravity: rolled, by: 1.0 / 60) }
        #expect(simd_length(parallax.lean) < 0.1 * degree)
        // Off (Reduce Motion, a finger down): whatever lean there was fades within half a second.
        for _ in 0..<10 { parallax.advance(gravity: held, by: 1.0 / 60) }
        #expect(simd_length(parallax.lean) > 0.5 * degree)
        for _ in 0..<30 { parallax.advance(gravity: nil, by: 1.0 / 60) }
        #expect(simd_length(parallax.lean) < 0.05 * degree)
    }
}
