// The sequence tracker on the data helper's labelled recordings. The bundled clip runs with
// every `swift test`; the helper's whole set (about a gigabyte, outside this repository)
// runs when TRAFFBILD_SEQUENCES names it, best in release:
//
//   TRAFFBILD_SEQUENCES=~/Developer/Sandbox/skjuttavla/Exports/dataset/sequences/sample \
//     swift test -c release -Xswiftc -enable-testing --filter "evaluation"

import Foundation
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
