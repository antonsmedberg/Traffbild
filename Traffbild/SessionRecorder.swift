import Foundation
import Observation
import SwiftData
import TraffbildCore

/// Skjut's one state machine: the card on the board and the session it goes into, whatever
/// the shots come from. A series is tapped in: it starts with "Starta serie" or the first
/// tap, fills one card, and ends when the card is full or the shooter ends it. Followed shots
/// come in series of their own, and a reviewed photo replaces the card. The session ends when
/// the shooter ends it, saved; one with no shots is not kept.
@MainActor
@Observable
final class SessionRecorder {
    let card: BoardCard
    let tracking = Tracking()
    /// A tapped series is open: started, and not ended by the shooter.
    private var seriesOpen = false
    /// The fresh cards started so far, so that each can look different.
    private(set) var cardsStarted = 0

    init(_ shots: [Shot] = []) {
        card = BoardCard(shots)
    }

    var session: Session? { card.session }
    var isFollowing: Bool { tracking.isActive }
    /// A tapped series is under way: taps go onto its card until it is full. A hole taken off
    /// a full card makes room in the same series again.
    var seriesRunning: Bool { seriesOpen && !card.isFull }

    /// A fresh card for the next series of the session, which starts now if none is under way.
    func startSeries(caliber: Double, in context: ModelContext) {
        card.beginSeries(caliber: caliber, at: .now, in: context)
        seriesOpen = true
        cardsStarted += 1
    }

    /// What the scoreboard counts beside the card's own series: while a session is under way,
    /// its total and its inner tens, the same as its summary; without one, no total and the
    /// card's inner tens.
    func sessionFigures(caliber: Double) -> (total: Int?, innerTens: Int) {
        guard let stats = session?.stats else {
            return (nil, card.shots.filter { $0.scored(caliber: caliber).innerTen }.count)
        }
        return (stats.total, stats.innerTens)
    }

    /// The series ends as it is: the card stays on show, saved, until the next one starts.
    func endSeries() {
        seriesOpen = false
    }

    /// A hole tapped in. On a found card (a photo's, or followed), or while shots are
    /// followed, it is one the finder missed, while there is room. Otherwise it is the series'
    /// next shot: without a series under way, or on a full card, the next series starts first.
    @discardableResult
    func tap(_ shot: Shot, caliber: Double, in context: ModelContext) -> CardShot? {
        if card.isFound || isFollowing {
            return card.add(shot, origin: .tapped, caliber: caliber, in: context)
        }
        if !seriesRunning { startSeries(caliber: caliber, in: context) }
        return card.add(shot, origin: .tapped, caliber: caliber, in: context)
    }

    /// The session ends, saved; following stops with it. A tapped series with no holes, never
    /// shot in or emptied by Ångra, is not kept, nor a session left with no holes; a found
    /// series whose holes were all taken away stays, its edits being what the finder got
    /// wrong. The session, if it is kept.
    @discardableResult
    func endSession(in context: ModelContext) -> Session? {
        if isFollowing { tracking.stop() }
        #if DEBUG
        stopDemo()
        #endif
        seriesOpen = false
        guard let ended = card.endSession() else { return nil }
        for series in ended.series where series.holes.isEmpty && series.shots.allSatisfy({ $0.origin == .tapped }) {
            context.delete(series)
        }
        let kept = ended.series.contains { !$0.holes.isEmpty }
        if !kept { context.delete(ended) }
        // Only leftovers go if this fails: every hole is saved already.
        _ = context.saveOrRollback()
        return kept ? ended : nil
    }

    /// Reads a recording (the app's own copy) for its shots, into the session under way.
    func follow(_ url: URL, caliber: Double) {
        #if DEBUG
        stopDemo()
        #endif
        seriesOpen = false
        card.startFollowing()
        tracking.read(url, caliber: caliber)
    }

    /// Follows the card through the camera, into the session under way.
    func watch(caliber: Double) async {
        #if DEBUG
        stopDemo()
        #endif
        seriesOpen = false
        card.startFollowing()
        await tracking.watch(caliber: caliber)
    }

    /// The followed shots after the first `old` go onto the card, each series on a fresh one.
    /// True when a fresh card was started.
    func receiveFollowed(after old: Int, in context: ModelContext) -> Bool {
        let origin: ShotOrigin = tracking.source == .camera ? .camera : .recording
        let fresh = card.receive(tracking.shots.dropFirst(old), origin: origin, caliber: tracking.caliber, dated: tracking.date(of:), in: context)
        if fresh { cardsStarted += 1 }
        return fresh
    }

    /// A reviewed photo's holes replace the card, linked to the series they are saved as; it
    /// is a session of its own, so the one under way ends, and so does following.
    func place(_ holes: [Shot], series: Series?, in context: ModelContext) {
        endSession(in: context)
        card.place(holes, series: series)
        cardsStarted += 1
    }

    #if DEBUG
    /// Demo shots are coming in (debug builds only).
    private(set) var demoRunning = false
    @ObservationIgnored private var demo: Task<Void, Never>?

    /// Shots from a seeded shooter, one every `interval`, put in as taps on a fresh series, as
    /// if they came live from the box: Skjut running without a camera, a recording or a finger.
    /// They go on, series after series, until stopped, the session ends or another source
    /// takes over.
    func startDemo(caliber: Double, in context: ModelContext, every interval: Duration = .seconds(2)) {
        stopDemo()
        if isFollowing { tracking.stop() }
        startSeries(caliber: caliber, in: context)
        demoRunning = true
        demo = Task { [weak self] in
            var random = SeededRandom(seed: .random(in: 1...(.max)))
            // A little low and left, as a right-handed shooter often is.
            let shooter = ShooterModel(sigma: 24, aspect: 1.1, bias: Point(x: -5, y: -7), flyerRate: 0.04)
            while true {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                // The recorder gone, the demo goes with it.
                guard let self else { return }
                let point = simulateShot(shooter, &random)
                tap(Shot(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10), caliber: caliber, in: context)
            }
        }
    }

    func stopDemo() {
        demo?.cancel()
        demo = nil
        demoRunning = false
    }
    #endif
}
