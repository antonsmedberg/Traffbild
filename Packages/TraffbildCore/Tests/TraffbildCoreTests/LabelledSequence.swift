// The data helper's labelled sequences (Exports/dataset/sequences, SPEC "Sequences"): a card
// filmed while its holes appear one at a time, with each hole's place, value and the frame
// it first shows in. Runs the tracker over one and measures it against the labels.

import Foundation
import Testing
@testable import TraffbildCore

/// One sequence folder: `sequence.json` and `video.mp4`.
struct LabelledSequence {
    struct Hole: Decodable {
        let id: Int
        let mm: [Double]
        let value: Int
        let fired: Int
        /// The first frame the hole shows in; nil when it never does.
        let firstSeen: Int?
    }

    struct Info: Decodable {
        let name: String
        let mode: String
        let fps: Double
        let frames: Int
        let caliber: Double
        let sheet: String
        let holes: [Hole]
    }

    let folder: URL
    let info: Info

    init(_ folder: URL) throws {
        self.folder = folder
        info = try JSONDecoder().decode(Info.self, from: Data(contentsOf: folder.appendingPathComponent("sequence.json")))
    }

    var video: URL { folder.appendingPathComponent("video.mp4") }

    /// Each frame's true mapping from target mm (x right, y up) to pixels, and pixels per mm,
    /// where the card is in view (`labels.jsonl`).
    func mappings() throws -> [Int: (homography: [Double], pixelsPerMM: Double)] {
        struct Line: Decodable {
            let frame: Int
            let homography: [Double]?
            let pixelsPerMM: Double?
        }
        let text = try String(contentsOf: folder.appendingPathComponent("labels.jsonl"), encoding: .utf8)
        var out: [Int: (homography: [Double], pixelsPerMM: Double)] = [:]
        for line in text.split(separator: "\n") {
            let label = try JSONDecoder().decode(Line.self, from: Data(line.utf8))
            if let h = label.homography, let ppm = label.pixelsPerMM { out[label.frame] = (h, ppm) }
        }
        return out
    }
}

extension [Double] {
    /// This homography (9 numbers, row-major) applied to a target point.
    func apply(_ p: Point) -> CGPoint {
        let w = self[6] * p.x + self[7] * p.y + self[8]
        return CGPoint(x: (self[0] * p.x + self[1] * p.y + self[2]) / w, y: (self[3] * p.x + self[4] * p.y + self[5]) / w)
    }
}

/// How the tracker did on one sequence.
struct SequenceMeasures {
    let name: String
    /// Holes that show in the sequence, and how many of them the tracker found.
    var shown = 0
    var found = 0
    /// Shots the tracker reported that match no hole.
    var falseHoles = 0
    /// Per found hole: frames from the one it first shows in to the one it was confirmed in.
    var delays: [Int] = []
    /// Per found hole: how far the tracker's centre is from the label's, mm.
    var errors: [Double] = []
    /// Per series of five, in firing order: the labels' total and the tracker's.
    var totals: [(labelled: Int, tracked: Int)] = []
    /// Frames given to the tracker, and the seconds it took over them.
    var frames = 0
    var seconds = 0.0
    /// Per locked frame: the lock's largest error over the black against the true mapping, mm.
    var lockErrors: [Double] = []
    /// Frames with the card in view where the tracker had no lock.
    var unlocked = 0

    var line: String {
        let delay = delays.isEmpty ? "-" : String(format: "%.1f", Double(delays.reduce(0, +)) / Double(delays.count))
        let error = errors.isEmpty ? "-" : String(format: "%.2f", errors.sorted()[errors.count / 2])
        let series = totals.map { "\($0.labelled)/\($0.tracked)" }.joined(separator: " ")
        let rate = frames > 0 ? String(format: "%.0f", seconds / Double(frames) * 1000) : "-"
        let sorted = lockErrors.sorted()
        let lock = sorted.isEmpty ? "-" : String(format: "%.2f / %.2f", sorted[sorted.count / 2], sorted[min(sorted.count - 1, sorted.count * 95 / 100)])
        return "| \(name) | \(found)/\(shown) | \(falseHoles) | \(delay) | \(delays.max().map(String.init) ?? "-") | \(error) | \(series) | \(lock) | \(unlocked) | \(rate) |"
    }

    static let header = """
        | Sequence | Found | False | Frames late, mean | Most | Error, median mm | Series totals, label/tracked | Lock error mm, median / 95 % | Frames unlocked | ms per frame |
        |---|---|---|---|---|---|---|---|---|---|
        """
}

extension LabelledSequence {
    /// Runs a tracker over the video at `perSecond` frames a second and measures it.
    func measure(perSecond: Double, settings: SequenceTracker.Settings = .init()) async throws -> (shots: [TrackedShot], measures: SequenceMeasures) {
        var tracker = SequenceTracker(caliber: info.caliber, settings: settings)
        var measures = SequenceMeasures(name: info.name)
        let truth = try mappings()
        let clock = ContinuousClock()
        for try await (frame, time) in VideoFrames.sample(video, perSecond: perSecond) {
            let start = clock.now
            let seen = tracker.process(frame, at: time)
            let spent = clock.now - start
            measures.seconds += Double(spent.components.seconds) + Double(spent.components.attoseconds) * 1e-18
            measures.frames += 1
            guard let mapping = truth[Int((time * info.fps).rounded())] else { continue }
            guard seen.disk != nil, let lock = tracker.lock else {
                measures.unlocked += 1
                continue
            }
            let probes = [Point.zero] + (0..<8).map { Point(x: 70 * cos(Double($0) * .pi / 4), y: 70 * sin(Double($0) * .pi / 4)) }
            measures.lockErrors.append(probes.map { p in
                let ours = lock.framePoint(of: p), theirs = mapping.homography.apply(p)
                return hypot(ours.x - theirs.x, ours.y - theirs.y) / mapping.pixelsPerMM
            }.max() ?? 0)
        }
        let shown = info.holes.filter { $0.firstSeen != nil }
        measures.shown = shown.count
        // Each shot to the nearest hole not yet taken, within three-quarters of a calibre (3 mm at least).
        var taken = Set<Int>()
        for shot in tracker.shots {
            let near = shown.filter { !taken.contains($0.id) && hypot($0.mm[0] - shot.fit.x, $0.mm[1] - shot.fit.y) < max(3, 0.75 * info.caliber) }
                .min { hypot($0.mm[0] - shot.fit.x, $0.mm[1] - shot.fit.y) < hypot($1.mm[0] - shot.fit.x, $1.mm[1] - shot.fit.y) }
            guard let hole = near else {
                measures.falseHoles += 1
                continue
            }
            taken.insert(hole.id)
            measures.found += 1
            measures.delays.append(Int((shot.confirmed * info.fps).rounded()) - (hole.firstSeen ?? hole.fired))
            measures.errors.append(hypot(hole.mm[0] - shot.fit.x, hole.mm[1] - shot.fit.y))
        }
        // Series of five in firing order against the shots in the order they were found.
        let labelled = stride(from: 0, to: info.holes.count, by: Target.shotsPerSeries).map { start in
            info.holes[start..<min(start + Target.shotsPerSeries, info.holes.count)].reduce(0) { $0 + $1.value }
        }
        let tracked = tracker.series.map { $0.reduce(0) { $0 + scoreShot($1.fit.shot.point, caliber: info.caliber).value } }
        measures.totals = (0..<max(labelled.count, tracked.count)).map { (labelled.indices.contains($0) ? labelled[$0] : 0, tracked.indices.contains($0) ? tracked[$0] : 0) }
        return (tracker.shots, measures)
    }
}
