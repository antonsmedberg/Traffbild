import Foundation
import Observation
import SwiftData
import TraffbildCore

/// A hole on the card, and how it got there. Its id stays while it is on the card, so it
/// keeps its torn shape when other holes come and go.
struct CardShot: Hashable, Identifiable {
    var id: Int
    var shot: Shot
    var origin: ShotOrigin
}

/// The card on the board and the series it is saved as. Holes added, moved and taken away
/// on the card go into the store as edits; a reviewed photo comes in already saved; followed
/// shots are saved series by series, all in one session. A series deleted in Sessioner, or a
/// save that fails, lets go of the card before anything more is written; the card goes on.
@MainActor
@Observable
final class BoardCard {
    private(set) var holes: [CardShot]
    /// The saved series the card is: a reviewed photo's, or a followed series.
    private(set) var linked: Series?
    @ObservationIgnored private var nextID: Int
    /// The linked series' holes, by the card's hole ids.
    @ObservationIgnored private var linkedShots: [Int: StoredShot] = [:]
    /// The session the followed shots are saved in; nil until the first one comes.
    @ObservationIgnored private var trackedSession: Session?
    /// The series of the followed shots the card shows; nil before the first.
    @ObservationIgnored private var trackedSeries: Int?
    /// Whether followed shots still come onto the card: not once a photo has taken its place.
    @ObservationIgnored private var following = false

    init(_ shots: [Shot] = []) {
        holes = shots.enumerated().map { CardShot(id: $0.offset, shot: $0.element, origin: .photo) }
        nextID = shots.count
    }

    /// A save failed and the card let go of its series: for Skjut to say so, once.
    var saveFailed = false

    var shots: [Shot] { holes.map(\.shot) }

    /// The series the card is saved as and its session's date, while both still exist.
    var savedIn: (series: Int, date: Date)? {
        guard let linked, Self.exists(linked), let session = linked.session, Self.exists(session) else { return nil }
        return (linked.number, session.date)
    }

    /// A hole tapped in or followed, while the card has room for it: the new hole.
    @discardableResult
    func add(_ shot: Shot, origin: ShotOrigin, caliber: Double, in context: ModelContext) -> CardShot? {
        guard let hole = append(shot, origin: origin) else { return nil }
        keepLinked(caliber: caliber, in: context)
        return hole
    }

    /// A hole carried by hand to `shot`, step by step under the finger: the card follows,
    /// the store waits for the drop.
    func move(_ id: Int, to shot: Shot) {
        guard let index = holes.firstIndex(where: { $0.id == id }) else { return }
        holes[index].shot = shot
        holes[index].origin = .tapped
    }

    /// The carried hole let go: one edit, from where it was before the drag to where it was
    /// dropped, saved once.
    func drop(_ id: Int, caliber: Double, in context: ModelContext) {
        keepLinked(caliber: caliber, in: context)
    }

    func remove(_ id: Int, caliber: Double, in context: ModelContext) {
        guard let index = holes.firstIndex(where: { $0.id == id }) else { return }
        holes.remove(at: index)
        keepLinked(caliber: caliber, in: context)
    }

    /// The card's calibre changed: so does its session's.
    func caliberChanged(to caliber: Double, in context: ModelContext) {
        keepLinked(caliber: caliber, in: context)
    }

    /// A fresh card, saved as nothing.
    func clear() {
        holes = []
        unlink()
    }

    /// A reviewed photo's holes in place of the card, linked to the series they are saved as
    /// (its holes in the same order). The following ends: its next shots would land on the photo.
    func place(_ shots: [Shot], series: Series?) {
        endFollowing()
        clear()
        holes = shots.enumerated().map { CardShot(id: nextID + $0.offset, shot: $0.element, origin: .photo) }
        nextID += shots.count
        if let series, series.holes.count == holes.count {
            linked = series
            linkedShots = Dictionary(uniqueKeysWithValues: zip(holes.map(\.id), series.holes))
        }
    }

    /// Following starts again: its shots go into a session of their own.
    func startFollowing() {
        trackedSeries = nil
        trackedSession = nil
        following = true
    }

    func endFollowing() {
        trackedSeries = nil
        trackedSession = nil
        following = false
    }

    /// Followed shots onto the card as they come; each series of five starts a fresh card,
    /// saved as the next series of one session dated when its first shot was fired. True when
    /// a fresh card was started.
    @discardableResult
    func receive(_ followed: some Sequence<TrackedShot>, origin: ShotOrigin, caliber: Double, dated date: (TrackedShot) -> Date,
                 in context: ModelContext) -> Bool {
        guard following else { return false }
        var started = false
        for shot in followed {
            letGoOfDeleted()
            if shot.series != trackedSeries {
                clear()
                trackedSeries = shot.series
                started = true
            }
            append(shot.shot, origin: origin)
            if linked == nil {
                if trackedSession == nil {
                    let session = Session(date: date(shot), caliber: caliber)
                    context.insert(session)
                    trackedSession = session
                }
                linked = trackedSession?.addSeries()
            }
            // Saved now, before the next shot can start a fresh card.
            keepLinked(caliber: caliber, in: context)
        }
        return started
    }

    @discardableResult
    private func append(_ shot: Shot, origin: ShotOrigin) -> CardShot? {
        guard holes.count < Target.shotsPerSeries else { return nil }
        let hole = CardShot(id: nextID, shot: shot, origin: origin)
        holes.append(hole)
        nextID += 1
        return hole
    }

    /// The saved series follows the card's holes and calibre: a hole that came in is added, one
    /// tapped in is kept as a missed hole, and a move or a removal is kept as an edit with
    /// where the hole was.
    private func keepLinked(caliber: Double, in context: ModelContext) {
        letGoOfDeleted()
        guard let linked else { return }
        let now = Date.now
        for item in holes {
            if let stored = linkedShots[item.id] {
                stored.move(to: item.shot, at: now)
            } else {
                linkedShots[item.id] = item.origin == .tapped ? linked.addMissed(item.shot, at: now) : linked.add(item.shot, origin: item.origin)
            }
        }
        let kept = Set(holes.map(\.id))
        for (id, stored) in linkedShots where !kept.contains(id) {
            stored.remove(at: now)
            linkedShots[id] = nil
        }
        linked.session?.caliber = caliber
        guard context.saveOrRollback() else {
            // Rolled back: the series, or the session it was going into, may be gone with it.
            unlink()
            trackedSession = nil
            saveFailed = true
            return
        }
        if holes.isEmpty {
            unlink()
        }
    }

    private func unlink() {
        linked = nil
        linkedShots = [:]
    }

    /// A series or a session deleted since (in Sessioner) is let go of, unread.
    private func letGoOfDeleted() {
        if let linked, !(Self.exists(linked) && linked.session.map(Self.exists) == true) {
            unlink()
        }
        if let trackedSession, !Self.exists(trackedSession) {
            self.trackedSession = nil
        }
    }

    private static func exists(_ model: some PersistentModel) -> Bool {
        !model.isDeleted && model.modelContext != nil
    }
}
