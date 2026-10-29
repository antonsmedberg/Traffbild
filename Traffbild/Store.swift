import Foundation
import os
import SwiftData
import TraffbildCore

/// How a hole came into a series.
enum ShotOrigin: String, Codable {
    /// Tapped in on the board.
    case tapped
    /// Found in a photo.
    case photo
    /// Followed through a recording.
    case recording
    /// Followed through the camera.
    case camera
}

/// The sessions as first stored. A change to these models goes in a `StoreV2`, with a
/// stage in `SessionsMigrationPlan`.
enum StoreV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Session.self, Series.self, Shot.self, ShotEdit.self] }

    /// Series shot one after another at one calibre, dated when the first shot came.
    @Model
    final class Session {
        var date: Date
        /// Bullet diameter, mm.
        var caliber: Double
        @Relationship(deleteRule: .cascade, inverse: \Series.session)
        var series: [Series] = []

        init(date: Date, caliber: Double) {
            self.date = date
            self.caliber = caliber
        }
    }

    /// One series of a session, numbered from 1 in the order it was shot.
    @Model
    final class Series {
        var number: Int
        var session: Session?
        @Relationship(deleteRule: .cascade, inverse: \Shot.series)
        var shots: [Shot] = []

        init(number: Int) {
            self.number = number
        }
    }

    /// A hole in whole micrometres from the target centre (x right, y up), with the sd of
    /// its centre, numbered from 1 in the order it came. A hole taken away stays, marked
    /// removed, so its edits keep their history.
    @Model
    final class Shot {
        var number: Int
        var x: Int
        var y: Int
        var sd: Int
        var origin: ShotOrigin
        /// Marked by the shooter to check with a gauge.
        var flagged = false
        var removed = false
        var series: Series?
        @Relationship(deleteRule: .cascade, inverse: \ShotEdit.shot)
        var edits: [ShotEdit] = []

        init(number: Int, x: Int, y: Int, sd: Int, origin: ShotOrigin) {
            self.number = number
            self.x = x
            self.y = y
            self.sd = sd
            self.origin = origin
        }
    }

    /// A change to a hole made by hand, with what it was before, µm: moved (from and to),
    /// put in where the finder missed it (to only) or taken away (from only). Kept as pairs
    /// to train a hole finder on.
    @Model
    final class ShotEdit {
        var date: Date
        var fromX: Int?
        var fromY: Int?
        var toX: Int?
        var toY: Int?
        var shot: Shot?

        init(date: Date, from: (x: Int, y: Int)?, to: (x: Int, y: Int)?) {
            self.date = date
            fromX = from?.x
            fromY = from?.y
            toX = to?.x
            toY = to?.y
        }
    }
}

enum SessionsMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [StoreV1.self] }
    static var stages: [MigrationStage] { [] }
}

typealias Session = StoreV1.Session
typealias Series = StoreV1.Series
/// A stored hole; `Shot` is the core's value for scoring and drawing.
typealias StoredShot = StoreV1.Shot
typealias ShotEdit = StoreV1.ShotEdit

extension Session {
    var orderedSeries: [Series] { series.sorted { $0.number < $1.number } }

    /// The next series, numbered after the last. The session must be in a context.
    func addSeries() -> Series {
        let next = Series(number: (series.map(\.number).max() ?? 0) + 1)
        series.append(next)
        return next
    }

    var stats: SessionStats {
        let holes = orderedSeries.map(\.holes)
        var stats = sessionStats(holes.map { $0.map(\.shot) }, caliber: caliber)
        // The shooter's own flags count too, where the gauge check has not flagged the hole already.
        stats.flagged += holes.joined().filter { $0.flagged && !$0.shot.scored(caliber: caliber).checkWithGauge }.count
        return stats
    }
}

extension Series {
    /// The holes in the order they came, without the ones taken away.
    var holes: [StoredShot] { shots.filter { !$0.removed }.sorted { $0.number < $1.number } }

    /// A hole as it came: found in a photo, followed, or tapped in. The series must be in a context.
    @discardableResult
    func add(_ shot: TraffbildCore.Shot, origin: ShotOrigin) -> StoredShot {
        let stored = StoredShot(number: (shots.map(\.number).max() ?? 0) + 1, x: micrometres(shot.x), y: micrometres(shot.y),
                                sd: micrometres(shot.sd), origin: origin)
        shots.append(stored)
        return stored
    }

    /// A hole the finder missed, tapped in by hand: kept as an edit too.
    func addMissed(_ shot: TraffbildCore.Shot, at date: Date) -> StoredShot {
        let stored = add(shot, origin: .tapped)
        stored.edits.append(ShotEdit(date: date, from: nil, to: (stored.x, stored.y)))
        return stored
    }

    /// The holes as they now stand in a photo still being read, found again or changed
    /// there: no edits are kept for these.
    func replaceHoles(with holes: [TraffbildCore.Shot], origin: ShotOrigin) {
        for shot in shots { modelContext?.delete(shot) }
        shots = []
        for hole in holes { add(hole, origin: origin) }
    }
}

extension [StoredShot] {
    /// The score strip's boxes, flagged where the gauge check or the shooter flagged them.
    func cells(caliber: Double) -> [StripCell] {
        map { stored in
            let score = stored.shot.scored(caliber: caliber)
            return StripCell(value: score.value, innerTen: score.innerTen, checkWithGauge: score.checkWithGauge || stored.flagged)
        }
    }
}

extension StoredShot {
    /// The hole for scoring and drawing, in mm.
    var shot: TraffbildCore.Shot { TraffbildCore.Shot(x: Double(x) / 1000, y: Double(y) / 1000, sd: Double(sd) / 1000) }

    /// Moved by hand to `shot`, keeping where it was. A hole placed by hand is exact, so it
    /// takes the new sd too.
    func move(to shot: TraffbildCore.Shot, at date: Date) {
        let to = (x: micrometres(shot.x), y: micrometres(shot.y))
        guard to.x != x || to.y != y else { return }
        edits.append(ShotEdit(date: date, from: (x, y), to: to))
        x = to.x
        y = to.y
        sd = micrometres(shot.sd)
    }

    /// Taken away by hand: it stays, marked removed, with where it was.
    func remove(at date: Date) {
        guard !removed else { return }
        removed = true
        edits.append(ShotEdit(date: date, from: (x, y), to: nil))
    }
}

extension Logger {
    static let store = Logger(subsystem: "com.antonsmedberg.traffbild", category: "store")
}

extension ModelContext {
    /// Saves now rather than at the next autosave; false when the save failed. A failed save
    /// is logged and rolled back: a store refuses a change for a reason a retry won't mend,
    /// and kept in the context the change would ride along with every later save and make
    /// that fail too. The caller tells the shooter what was lost.
    func saveOrRollback() -> Bool {
        do {
            try save()
            return true
        } catch {
            Logger.store.error("Could not save the sessions: \(error.localizedDescription, privacy: .public)")
            rollback()
            return false
        }
    }
}

/// Where the sessions are kept.
enum SessionStore {
    /// A file of its own, so the store of earlier builds (`default.store`) is never opened.
    static func url(in directory: URL) -> URL {
        directory.appending(path: "Sessions.store")
    }

    /// The sessions on disk in `directory`, or in memory for the demo. A store that won't
    /// open is left as it is, and the sessions are kept in memory for this launch; `failed`
    /// says so, for the app to tell.
    static func open(in directory: URL = .applicationSupportDirectory, demo: Bool) -> (container: ModelContainer, failed: Bool) {
        let schema = Schema(versionedSchema: StoreV1.self)
        if !demo {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let configuration = ModelConfiguration(schema: schema, url: url(in: directory))
                return (try ModelContainer(for: schema, migrationPlan: SessionsMigrationPlan.self, configurations: configuration), false)
            } catch {
                Logger.store.error("Could not open the sessions: \(error.localizedDescription, privacy: .public)")
            }
        }
        return (inMemory(schema), !demo)
    }

    /// An empty store in memory: for the demo, previews and tests, and when the file won't open.
    static func inMemory(_ schema: Schema = Schema(versionedSchema: StoreV1.self)) -> ModelContainer {
        // Only a broken schema fails here, and the store tests would catch it.
        try! ModelContainer(for: schema, migrationPlan: SessionsMigrationPlan.self,
                            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }
}
