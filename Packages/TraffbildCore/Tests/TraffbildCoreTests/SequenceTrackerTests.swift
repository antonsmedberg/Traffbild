// The sequence tracker on the data helper's labelled recordings. The bundled clip runs with
// every `swift test`; the helper's whole set (about a gigabyte, outside this repository)
// runs when TRAFFBILD_SEQUENCES names it, best in release:
//
//   TRAFFBILD_SEQUENCES=~/Developer/Sandbox/skjuttavla/Exports/dataset/sequences/sample \
//     swift test -c release -Xswiftc -enable-testing --filter "evaluation"

import Foundation
import ImageIO
import Testing
@testable import TraffbildCore

@Suite("Sequence tracker", .serialized)
struct SequenceTrackerTests {
    /// Where the helper's sequences are, when asked for.
    static let sequences = ProcessInfo.processInfo.environment["TRAFFBILD_SEQUENCES"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }

    @Test("on a filmed card, three 9 mm holes are found one by one, near where they are, and none that aren't")
    func bundledClip() async throws {
        // The helper's range-001, a card filmed by hand from 1.8 m: its first 12 s at half size.
        let folder = try #require(Bundle.module.url(forResource: "range-001-start", withExtension: nil, subdirectory: "Resources/Sequences"))
        let sequence = try LabelledSequence(folder)
        let (shots, measures) = try await sequence.measure(perSecond: 2.5)
        Attachment.record(SequenceMeasures.header + "\n" + measures.line, named: "bundled-clip.md")
        #expect(measures.frames == 30, "frames read: \(measures.frames)")
        #expect(measures.found == 3 && measures.falseHoles == 0, "\(measures.line)")
        // Each within two of its own sd (and half a millimetre) of the label: the sd is honest.
        for shot in shots {
            let hole = try #require(sequence.info.holes.min { hypot($0.mm[0] - shot.fit.x, $0.mm[1] - shot.fit.y) < hypot($1.mm[0] - shot.fit.x, $1.mm[1] - shot.fit.y) })
            let miss = hypot(hole.mm[0] - shot.fit.x, hole.mm[1] - shot.fit.y)
            #expect(miss <= 2 * shot.fit.sd + 0.5, "shot \(shot.number) is \(miss) mm off with sd \(shot.fit.sd)")
        }
        // Counted within two and a half seconds, in firing order, and the series adds up.
        #expect(measures.delays.allSatisfy { $0 <= 25 }, "frames late: \(measures.delays)")
        #expect(shots.map(\.number) == [1, 2, 3] && shots.allSatisfy { $0.series == 0 })
        #expect(measures.totals.allSatisfy { $0.labelled == $0.tracked }, "series totals \(measures.totals)")
        #expect((measures.lockErrors.sorted().dropFirst(measures.lockErrors.count / 2).first ?? 9) < 1, "the lock's median error")
    }

    @Test("through a scope whose field the black fills, the printed rings place the card")
    func ringLock() throws {
        // The helper's scope-006 at frame 400: 4.25 px/mm, the eyepiece's field about 82 mm
        // round, the target's centre 20 mm off its middle, so the black's edge hardly shows.
        let folder = try #require(Bundle.module.url(forResource: "scope-006-frame-400", withExtension: nil, subdirectory: "Resources/Sequences"))
        let source = try #require(CGImageSourceCreateWithURL(folder.appendingPathComponent("frame.jpg") as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let frame = try Bitmap(image, width: image.width, height: image.height)
        struct Label: Decodable {
            let homography: [Double]
            let pixelsPerMM: Double
        }
        let label = try JSONDecoder().decode(Label.self, from: Data(contentsOf: folder.appendingPathComponent("label.json")))

        let found = try ringDisk(in: frame, near: nil)
        // The label's pixels count the first pixel's centre as (0.5, 0.5).
        let truth = label.homography.apply(.zero)
        let miss = hypot(found.ellipse.center.x + 0.5 - truth.x, found.ellipse.center.y + 0.5 - truth.y) / label.pixelsPerMM
        let scale = (found.ellipse.a * found.ellipse.b).squareRoot() / Target.blackRadius
        #expect(miss < 0.5, "the centre is \(miss) mm off")
        #expect(abs(scale / label.pixelsPerMM - 1) < 0.01, "\(scale) px/mm against \(label.pixelsPerMM)")

        // Locked through the rings, levelled on the figures from the photo's up (the camera is
        // rolled 8 degrees), the card's points land where the label has them.
        let lock = try lockCard(in: frame, hint: PhotoHint(centre: found.ellipse.center, radius: Target.blackRadius * scale), previous: nil, pixelsPerMM: 4, frameMM: 280).lock
        let probes = [Point.zero] + (0..<8).map { Point(x: 60 * cos(Double($0) * .pi / 4), y: 60 * sin(Double($0) * .pi / 4)) }
        let worst = probes.map { p in
            let (ours, theirs) = (lock.framePoint(of: p), label.homography.apply(p))
            return hypot(ours.x - theirs.x, ours.y - theirs.y) / label.pixelsPerMM
        }.max() ?? .infinity
        #expect(worst < 0.5, "the lock is \(worst) mm off 60 mm out")
    }

    @Test("a reading that stopped after a frame goes on from the next step, with the frames it would have read")
    func resumedReading() async throws {
        let video = try #require(Bundle.module.url(forResource: "range-001-start", withExtension: nil, subdirectory: "Resources/Sequences"))
            .appendingPathComponent("video.mp4")
        func frames(_ sequence: VideoFrames) async throws -> [(frame: Bitmap, time: Double)] {
            var out: [(frame: Bitmap, time: Double)] = []
            for try await frame in sequence { out.append(frame) }
            return out
        }
        let whole = try await frames(VideoFrames(video, perSecond: 2.5))
        let stop = whole.count / 2
        let rest = try await frames(VideoFrames(video, perSecond: 2.5).resuming(after: whole[stop - 1].time))
        #expect(rest.map(\.time) == whole[stop...].map(\.time))
        #expect(rest.first?.frame.data == whole[stop].frame.data)
    }

    @Test("a card too small in the frame for its holes to show is followed, but nothing on it is counted")
    func tooSmall() async throws {
        let folder = try #require(Bundle.module.url(forResource: "range-001-start", withExtension: nil, subdirectory: "Resources/Sequences"))
        // The clip's 9 mm holes are about 7 pixels across: looking only for holes of 14 or more, it sees none.
        var settings = SequenceTracker.Settings()
        settings.smallestHole = 14
        var tracker = SequenceTracker(caliber: 9, settings: settings)
        var frames: [TrackerFrame] = []
        for try await (frame, time) in VideoFrames(folder.appendingPathComponent("video.mp4"), perSecond: 0.5) {
            frames.append(tracker.process(frame, at: time))
        }
        #expect(frames.count == 6 && frames.allSatisfy { $0.disk != nil && $0.tooSmall && $0.shots.isEmpty })
        #expect(tracker.shots.isEmpty)
    }

    @Test("a lock carried to the next frame keeps the card's turn, however the disk's axis was named")
    func carriedTurn() async throws {
        let folder = try #require(Bundle.module.url(forResource: "range-001-start", withExtension: nil, subdirectory: "Resources/Sequences"))
        var frames = VideoFrames(folder.appendingPathComponent("video.mp4"), perSecond: 1).makeAsyncIterator()
        let frame = try #require(try await frames.next()).frame
        let first = try lockCard(in: frame, hint: try #require(findBlackDisk(in: frame)), previous: nil, pixelsPerMM: 3, frameMM: 280).lock
        // The same lock with its ellipse named the other way round (a for b, the axis a quarter
        // turn on) and the turn to match: it maps the card exactly as before. A nearly round
        // disk's axis comes out of the fit at any angle, so a lock can be named either way.
        var renamed = first
        renamed.ellipse = PixelEllipse(center: first.ellipse.center, a: first.ellipse.b, b: first.ellipse.a, angle: first.ellipse.angle + .pi / 2)
        renamed.turn = first.turn + .pi / 2
        // The next frame: the same picture squeezed 4 % round the disk's centre, across x or y,
        // whichever lies nearer the disk's short axis, so that its axis is well defined.
        let short = first.ellipse.angle + (first.ellipse.a >= first.ellipse.b ? .pi / 2 : 0)
        let alongX = abs(cos(short)) >= abs(sin(short))
        let centre = first.ellipse.center
        func squeezed(_ p: CGPoint) -> CGPoint {
            alongX ? CGPoint(x: centre.x + 0.96 * (p.x - centre.x), y: p.y) : CGPoint(x: p.x, y: centre.y + 0.96 * (p.y - centre.y))
        }
        var next = Bitmap(width: frame.width, height: frame.height)
        for y in 0..<frame.height {
            for x in 0..<frame.width {
                let p = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                let source = alongX ? CGPoint(x: centre.x + (p.x - centre.x) / 0.96, y: p.y) : CGPoint(x: p.x, y: centre.y + (p.y - centre.y) / 0.96)
                let (sx, sy) = (min(frame.width - 1, max(0, Int(source.x))), min(frame.height - 1, max(0, Int(source.y))))
                for channel in 0..<4 { next.data[(y * frame.width + x) * 4 + channel] = frame.data[(sy * frame.width + sx) * 4 + channel] }
            }
        }
        let radius = (first.ellipse.a * first.ellipse.b).squareRoot()
        for previous in [first, renamed] {
            let carried = try lockCard(in: next, hint: PhotoHint(centre: centre, radius: radius), previous: previous, pixelsPerMM: 3, frameMM: 280, relevel: false).lock
            let probes = [Point.zero] + (0..<8).map { Point(x: 70 * cos(Double($0) * .pi / 4), y: 70 * sin(Double($0) * .pi / 4)) }
            let worst = probes.map { p in
                let (ours, truth) = (carried.framePoint(of: p), squeezed(first.framePoint(of: p)))
                return hypot(ours.x - truth.x, ours.y - truth.y) / first.sourcePixelsPerMM
            }.max() ?? 0
            #expect(worst < 0.5, "carried from the lock as \(previous.ellipse.angle == first.ellipse.angle ? "found" : "renamed"): \(worst) mm off")
        }
    }

    @Test("a box mean is the mean over the square round each pixel, edges included (seeded)")
    func boxMeans() {
        var random = SeededRandom(seed: 5)
        let size = 23
        let values = (0..<(size * size)).map { _ in Float(random.next(in: -1, 1)) }
        for radius in [0, 1, 4] {
            let means = boxMean(values, size: size, radius: radius)
            for (x, y) in [(0, 0), (22, 3), (11, 11), (5, 22)] {
                var sum: Float = 0, count = 0
                for v in max(0, y - radius)...min(size - 1, y + radius) {
                    for u in max(0, x - radius)...min(size - 1, x + radius) {
                        sum += values[v * size + u]
                        count += 1
                    }
                }
                #expect(abs(means[y * size + x] - sum / Float(count)) < 1e-5, "seed 5, radius \(radius), (\(x), \(y))")
            }
        }
    }

    @Test("a frame slipped by a pixel and a half, turned a little and lit differently is lined up again")
    func alignment() {
        let size = 160
        // Rings and spokes, like a target's print, at the reference.
        func print(_ x: Double, _ y: Double) -> Float {
            let r = hypot(x, y), a = atan2(y, x)
            return Float(120 + 80 * sin(r / 3) + 30 * cos(6 * a))
        }
        let c = Double(size) / 2
        let reference = (0..<(size * size)).map { print(Double($0 % size) - c, Double($0 / size) - c) }
        // The frame: the print moved by (1.6, -1.2), turned 0.4 degrees, at 1.15 times the light and 6 brighter.
        let turn = 0.4 * Double.pi / 180
        let frame = (0..<(size * size)).map { i -> Float in
            let (x, y) = (Double(i % size) - c - 1.6, Double(i / size) - c + 1.2)
            return 1.15 * print(cos(turn) * x + sin(turn) * y, -sin(turn) * x + cos(turn) * y) + 6
        }
        let use = (0..<(size * size)).map { i in hypot(Double(i % size) - c, Double(i / size) - c) < 60 }
        func rms(_ image: [Float]) -> Double {
            let inside = image.indices.filter { use[$0] }
            return (inside.reduce(0) { $0 + pow(Double(image[$1] - reference[$1]), 2) } / Double(inside.count)).squareRoot()
        }
        let before = rms(frame), after = rms(aligned(frame, to: reference, size: size, use: use))
        #expect(after < 0.05 * before, "the difference went from \(before) to \(after)")
    }
    @Test("evaluation on the helper's sequences: found, late, false and series totals", .enabled(if: sequences != nil))
    func evaluation() async throws {
        let root = try #require(Self.sequences)
        let folders = FileManager.default.fileExists(atPath: root.appendingPathComponent("sequence.json").path)
            ? [root]
            : try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { folder in
                // A sequence still being rendered has no video yet.
                ["sequence.json", "video.mp4"].allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let perSecond = Double(ProcessInfo.processInfo.environment["TRAFFBILD_RATE"] ?? "5") ?? 5
        var lines: [String] = []
        for folder in folders {
            let sequence = try LabelledSequence(folder)
            let (shots, measures) = try await sequence.measure(perSecond: perSecond)
            lines.append(measures.line)
            print("TRACKER \(measures.line)")
            for shot in shots {
                print(String(format: "TRACKER   %@ shot %d at (%.1f, %.1f) sd %.2f appeared %.1f s confirmed %.1f s", sequence.info.name, shot.number, shot.fit.x, shot.fit.y,
                             shot.fit.sd, shot.appeared, shot.confirmed))
            }
        }
        let table = SequenceMeasures.header + "\n" + lines.joined(separator: "\n")
        Attachment.record(table, named: "tracker-measures.md")
        print(table)
    }
}
