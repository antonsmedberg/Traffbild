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
    /// Flagged by the shooter to check with a gauge.
    var flagged = false
}

/// The card on the board and the series it is saved as. A series tapped in, or followed, is
/// saved as the next series of the session under way; a reviewed photo comes in already
/// saved. Holes added, moved and taken away on a found series' card are kept as edits beside
/// what was found. A series deleted in Sessioner lets go of the card before anything more is
/// written; the card goes on. A save that fails is rolled back and redone with the next change.
@MainActor
@Observable
final class BoardCard {
    private(set) var holes: [CardShot]
    /// The saved series the card is: tapped in, followed, or a reviewed photo's.
    private(set) var linked: Series?
    /// The session the card's series go into, while it still exists: nil until the first
    /// series of one starts, and once it is deleted in Sessioner, before anything reads it.
    var session: Session? {
        guard let openSession, Self.exists(openSession) else { return nil }
        return openSession
    }
    private var openSession: Session?
    /// The holes a card takes: a series' length.
    var capacity = Target.shotsPerSeries
    @ObservationIgnored private var nextID: Int
    /// The linked series' holes, by the card's hole ids.
    @ObservationIgnored private var linkedShots: [Int: StoredShot] = [:]
    /// The card holds the followed series under way; not before the first followed shot.
    @ObservationIgnored private var followedCard = false
    /// Whether followed shots still come onto the card: not once a photo has taken its place.
    @ObservationIgnored private var following = false
    /// The linked series is the shooter's own, tapped in: a hole tapped in is one of its shots,
    /// not one a finder missed.
    @ObservationIgnored private var byHand = false
    /// The linked series went with a failed save: the next change saves the card as a new one.
    @ObservationIgnored private var relink = false

    init(_ shots: [Shot] = []) {
        holes = shots.enumerated().map { CardShot(id: $0.offset, shot: $0.element, origin: .photo) }
        nextID = shots.count
    }

    /// A save failed and was rolled back: for Skjut to say so, once.
    var saveFailed = false
    /// How the card's changes are saved: rolled back when the store refuses them. A test can
    /// make a save fail.
    @ObservationIgnored var saveChanges: @MainActor (ModelContext) -> Bool = { $0.saveOrRollback() }

    var shots: [Shot] { holes.map(\.shot) }
    var isFull: Bool { holes.count >= capacity }
    /// The card is a found series (a photo's, or followed): a hole tapped in is one the finder
    /// missed, not the next shot.
    var isFound: Bool { linked != nil && !byHand }

    /// The series the card is saved as and its session's date, while both still exist.
    var savedIn: (series: Int, date: Date)? {
        guard let linked, Self.exists(linked), let session = linked.session, Self.exists(session) else { return nil }
        return (linked.number, session.date)
    }

    /// A hole tapped in or followed, while the card has room for it: the new hole. Tapped in
    /// while following, before the first followed shot, it starts the followed series' card,
    /// saved as that series' first, missed, hole.
    @discardableResult
    func add(_ shot: Shot, origin: ShotOrigin, caliber: Double, in context: ModelContext) -> CardShot? {
        if following && !followedCard {
            clear()
            followedCard = true
            linkFollowedSeries(at: .now, caliber: caliber, in: context)
        }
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
        relink = false
    }

    /// A fresh card for a series tapped in, saved as the next series of the session under way,
    /// or of a new one started at `date`. A series with no holes yet, or none left after Ångra,
    /// is gone on with.
    func beginSeries(caliber: Double, at date: Date, in context: ModelContext) {
        letGoOfDeleted()
        // A series tapped in ends any following.
        following = false
        followedCard = false
        if byHand, let linked, linked.holes.isEmpty { return }
        clear()
        let session = session ?? newSession(at: date, caliber: caliber, in: context)
        linked = session.addSeries()
        byHand = true
        save(in: context)
    }

    /// The session ends; the card stays on show as it is, saved. The session, if it had one.
    @discardableResult
    func endSession() -> Session? {
        letGoOfDeleted()
        let ended = session
        openSession = nil
        followedCard = false
        following = false
        unlink()
        relink = false
        return ended
    }

    /// Flags a hole to check with a gauge, or takes the flag off.
    func toggleFlag(_ id: Int, in context: ModelContext) {
        guard let index = holes.firstIndex(where: { $0.id == id }) else { return }
        holes[index].flagged.toggle()
        letGoOfDeleted()
        guard let stored = linkedShots[id] else { return }
        stored.flagged = holes[index].flagged
        save(in: context)
    }

    /// A reviewed photo's holes in place of the card, linked to the series they are saved as
    /// (its holes in the same order). The following ends: its next shots would land on the photo.
    func place(_ shots: [Shot], series: Series?) {
        endFollowing()
        clear()
        byHand = false
        holes = shots.enumerated().map { CardShot(id: nextID + $0.offset, shot: $0.element, origin: .photo) }
        nextID += shots.count
        if let series, series.holes.count == holes.count {
            linked = series
            linkedShots = Dictionary(uniqueKeysWithValues: zip(holes.map(\.id), series.holes))
        }
    }

    /// Following starts: its series go into the session under way, or a new one.
    func startFollowing() {
        followedCard = false
        following = true
    }

    /// Following ends, and so does its session: the next series starts a new one.
    func endFollowing() {
        followedCard = false
        openSession = nil
        following = false
    }

    /// Followed shots onto the card as they come, each saved as the next series of one
    /// session dated when its first shot was fired. The holes on the card decide where a
    /// series ends, a hole tapped in as missed counting as one of its shots: the first followed
    /// shot, and the first after a full card, start a fresh card. True when one was started.
    @discardableResult
    func receive(_ followed: some Sequence<TrackedShot>, origin: ShotOrigin, caliber: Double, dated date: (TrackedShot) -> Date,
                 in context: ModelContext) -> Bool {
        guard following else { return false }
        var started = false
        for shot in followed {
            letGoOfDeleted()
            if !followedCard || isFull {
                clear()
                followedCard = true
                started = true
            }
            append(shot.shot, origin: origin)
            if linked == nil {
                linkFollowedSeries(at: date(shot), caliber: caliber, in: context)
            }
            // Saved now, before the next shot can start a fresh card.
            keepLinked(caliber: caliber, in: context)
        }
        return started
    }

    /// The card saved as the next followed series of the session under way, or of a new one
    /// started at `date`.
    private func linkFollowedSeries(at date: Date, caliber: Double, in context: ModelContext) {
        let session = session ?? newSession(at: date, caliber: caliber, in: context)
        linked = session.addSeries()
        byHand = false
    }

    private func newSession(at date: Date, caliber: Double, in context: ModelContext) -> Session {
        let session = Session(date: date, caliber: caliber)
        context.insert(session)
        openSession = session
        return session
    }

    @discardableResult
    private func append(_ shot: Shot, origin: ShotOrigin) -> CardShot? {
        guard !isFull else { return nil }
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
        if linked == nil, relink {
            let session = session ?? newSession(at: .now, caliber: caliber, in: context)
            linked = session.addSeries()
            relink = false
        }
        guard let linked else { return }
        let now = Date.now
        for item in holes {
            if let stored = linkedShots[item.id] {
                stored.move(to: item.shot, at: now)
                // A flag a rolled-back save took back is set again.
                if stored.flagged != item.flagged { stored.flagged = item.flagged }
            } else {
                let stored = item.origin == .tapped && !byHand ? linked.addMissed(item.shot, at: now) : linked.add(item.shot, origin: item.origin)
                stored.flagged = item.flagged
                linkedShots[item.id] = stored
            }
        }
        let kept = Set(holes.map(\.id))
        var removed: [Int: StoredShot] = [:]
        for (id, stored) in linkedShots where !kept.contains(id) {
            stored.remove(at: now)
            linkedShots[id] = nil
            removed[id] = stored
        }
        linked.session?.caliber = caliber
        save(in: context, removing: removed)
    }

    /// Saves. A save the store refuses is rolled back: what was saved before stays saved and
    /// linked, and what the change added is gone, so the holes it held are saved with the next
    /// change and a removal it held is tried again; a series or session it made is made again.
    /// Nothing saved before is saved twice. Skjut says so.
    private func save(in context: ModelContext, removing removed: [Int: StoredShot] = [:]) {
        guard !saveChanges(context) else { return }
        saveFailed = true
        linkedShots = linkedShots.filter { Self.exists($0.value) }
        for (id, stored) in removed where Self.exists(stored) {
            linkedShots[id] = stored
        }
        if let openSession, !Self.exists(openSession) {
            self.openSession = nil
        }
        if let linked, !Self.exists(linked) {
            unlink()
            relink = true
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
        if let openSession, !Self.exists(openSession) {
            self.openSession = nil
        }
    }

    private static func exists(_ model: some PersistentModel) -> Bool {
        !model.isDeleted && model.modelContext != nil
    }
}
