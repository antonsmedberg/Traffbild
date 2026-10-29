// The card's pose: a point in the view and a point on the card map onto each other, a zoom
// keeps the point under the fingers, and a pan moves the card with them.

import CoreGraphics
import Testing
import TraffbildCore
@testable import TraffbildBoard

@Suite("The board's pose")
struct BoardPoseTests {
    let view = CGSize(width: 390, height: 390)

    @Test("straight, the middle of the view is the middle of the card, and the card fills the view's height with a margin")
    func straight() throws {
        let centre = try #require(BoardPose.straight.cardPoint(at: CGPoint(x: 195, y: 195), in: view))
        #expect(abs(centre.x) < 1e-9 && abs(centre.y) < 1e-9)
        // The card's plane fills the height with 5 % to spare; its waved edge, at most 1.2 mm
        // nearer the camera, shows a tenth of a point further out at most.
        let reach = tan(BoardPose.straight.fieldOfView(aspect: 1) / 2) * BoardPose.distance * 1000
        #expect(abs(reach - BoardPrint.cardHeight / 2 * 1.05) < 1e-9)
        let top = try #require(BoardPose.straight.viewPoint(of: Point(x: 0, y: BoardPrint.cardHeight / 2), in: view))
        #expect(abs(top.y - 195 * (1 - 1 / 1.05)) < 0.1)
    }

    @Test("view points and card points map onto each other at any tilt, twist, zoom and pan (seeded)")
    func roundTrip() throws {
        var random = SeededRandom(seed: 27)
        for _ in 0..<500 {
            let pose = BoardPose(pitch: random.next(in: -0.7, 0.7), yaw: random.next(in: -0.7, 0.7), roll: random.next(in: -0.35, 0.35),
                                 zoom: random.next(in: 1, 8), pan: SIMD2(random.next(in: -0.05, 0.05), random.next(in: -0.05, 0.05)))
            let point = Point(x: random.next(in: -126, 126), y: random.next(in: -129.5, 129.5))
            let shown = try #require(pose.viewPoint(of: point, in: view))
            let back = try #require(pose.cardPoint(at: shown, in: view))
            #expect(hypot(back.x - point.x, back.y - point.y) < 1e-6, "seed 27: \(pose), \(point) came back as \(back)")
        }
    }

    @Test("a zoom keeps the card point under the fingers under them")
    func zoomAbout() throws {
        let fingers = CGPoint(x: 300, y: 120)
        for pose in [BoardPose.straight, BoardPose(pitch: 0.3, yaw: -0.5, zoom: 2, pan: SIMD2(0.01, -0.02))] {
            let held = try #require(pose.cardPoint(at: fingers, in: view))
            let zoomed = pose.zoomed(by: 2.5, about: fingers, in: view)
            let after = try #require(zoomed.cardPoint(at: fingers, in: view))
            #expect(hypot(after.x - held.x, after.y - held.y) < 1e-6)
            #expect(abs(zoomed.zoom - min(8, pose.zoom * 2.5)) < 1e-12)
        }
    }

    @Test("a pan moves the straight card with the fingers")
    func panFollows() throws {
        let pose = BoardPose(zoom: 3)
        let point = Point(x: 20, y: -35)
        let before = try #require(pose.viewPoint(of: point, in: view))
        let after = try #require(pose.panned(by: CGSize(width: 40, height: -25), in: view).viewPoint(of: point, in: view))
        // Measured on the card's plane: a point the wave lifts toward the camera moves a
        // fraction of a percent further.
        #expect(abs(after.x - before.x - 40) < 40 * 0.002 && abs(after.y - before.y + 25) < 25 * 0.002)
    }

    @Test("tilt stops at 40 degrees, twist at 20 and zoom at 1 and 8; a twist is not straight")
    func limits() {
        let wild = BoardPose(pitch: 2, yaw: -2, roll: 1, zoom: 20, pan: SIMD2(5, -5)).clamped()
        #expect(wild.pitch == BoardPose.maxTilt && wild.yaw == -BoardPose.maxTilt && wild.roll == BoardPose.maxTwist && wild.zoom == 8)
        // Slid at most until the card's edge reaches the middle of the view.
        #expect(abs(wild.pan.x - 0.126) < 1e-12 && abs(wild.pan.y + 0.1295) < 1e-12)
        #expect(BoardPose(zoom: 0.2).clamped().zoom == 1)
        let target = BoardPose(pitch: 0.3, yaw: -0.2, zoom: 4, pan: SIMD2(0.01, 0))
        #expect(!target.isStraight && BoardPose.straight.isStraight && !BoardPose(roll: 0.01).isStraight)
    }

    @Test("a twist turns the card in its plane: anticlockwise, its right edge's middle rises")
    func twist() throws {
        let pose = BoardPose(roll: 15 * Double.pi / 180)
        let edge = try #require(pose.viewPoint(of: Point(x: 100, y: 0), in: view))
        let straight = try #require(BoardPose.straight.viewPoint(of: Point(x: 100, y: 0), in: view))
        #expect(edge.y < straight.y - 10 && edge.x < straight.x)
    }
}
