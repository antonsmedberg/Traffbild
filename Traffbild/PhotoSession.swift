import CoreImage
import Foundation
import Observation
import SwiftData
import TraffbildCore

/// A hole found in or placed on the photo, with what the finder found there (nil for a hole
/// put in by hand) and whether the shooter flagged it to check with a gauge.
struct PhotoHole: Identifiable, Hashable {
    let id: UUID
    var fit: HoleFit
    var confirmed: Bool
    let found: HoleFit?
    var flagged = false

    init(_ fit: HoleFit, confirmed: Bool, found: HoleFit? = nil) {
        id = UUID()
        self.fit = fit
        self.confirmed = confirmed
        self.found = found
    }
}

/// One photo from picking to scored holes: the black disk found (or tapped), the card
/// straightened, the holes found and fitted, then confirmed, flagged, removed, added or
/// moved, and saved as a session with each change kept beside what was found.
@MainActor
@Observable
final class PhotoSession {
    enum Phase: Equatable {
        case idle
        case reading
        /// The black disk was not found: the photo waits for a tap in the black.
        case needsTap
        case scored
        case failed(String)
    }

    private(set) var phase = Phase.idle
    var caliber = Caliber.twentyTwo
    /// The straightened card, 8 px/mm, the target centre in the middle.
    private(set) var card: CGImage?
    private(set) var frameMM = 280.0
    /// The photo as read, for a tap in the black.
    private(set) var photo: CGImage?
    /// When the photo was taken (its EXIF), for the series it is saved as; nil when it says nothing.
    private(set) var date: Date?
    private(set) var holes: [PhotoHole] = []
    /// Holes the finder found that were taken away, kept for the edits they make.
    private(set) var removed: [PhotoHole] = []
    /// How far the printed rings lie off the circles they were fitted to, mm RMS.
    private(set) var ringError: Double?
    /// Holes being fitted after a tap.
    private(set) var fitting = 0
    private var source: PhotoSource?
    private var measurement: PhotoMeasurement?

    /// The holes numbered the way the strip lists them: highest value first.
    var numbered: [PhotoHole] {
        holes.sorted { a, b in
            let (va, vb) = (value(a), value(b))
            return va != vb ? va > vb : hypot(a.fit.x, a.fit.y) < hypot(b.fit.x, b.fit.y)
        }
    }

    var hasPending: Bool { holes.contains { !$0.confirmed } }

    func value(_ hole: PhotoHole) -> Int { scoreShot(Point(x: hole.fit.x, y: hole.fit.y), caliber: caliber.diameter).value }

    func read(_ data: Data) async {
        phase = .reading
        holes = []
        removed = []
        card = nil
        do {
            let (source, hint) = try await Self.prepare(data)
            self.source = source
            date = source.date
            guard let hint else {
                photo = source.raw.cgImage()
                phase = .needsTap
                return
            }
            try await analyze(hint)
        } catch {
            phase = .failed("Kunde inte läsa fotot. Ta ett nytt rakt framifrån, med hela det svarta i bild.")
        }
    }

    func couldNotOpen() {
        phase = .failed("Kunde inte öppna fotot. Välj ett annat.")
    }

    /// A tap in the black, in the photo's pixels.
    func useTap(at point: CGPoint) async {
        guard let source, let hint = TraffbildCore.hint(around: point, in: source.raw) else {
            phase = .failed("Hittade inte det svarta runt trycket. Försök igen mitt i det svarta.")
            return
        }
        phase = .reading
        do {
            try await analyze(hint)
        } catch {
            phase = .failed("Kunde inte räta upp kortet. Ta ett nytt foto rakt framifrån.")
        }
    }

    private func analyze(_ hint: PhotoHint) async throws {
        guard let source else { return }
        let result = try await Self.analyze(source, hint: hint, caliber: caliber.diameter)
        measurement = result.measurement
        card = result.card
        frameMM = result.measurement.rectified.frameMM
        ringError = result.measurement.rectified.rms
        holes = result.holes.map { PhotoHole($0, confirmed: false, found: $0) }
        removed = []
        phase = .scored
    }

    /// A hole placed by a tap: fitted where a hole is close by, else kept where it was put.
    func add(at point: Point) async {
        guard let measurement else { return }
        fitting += 1
        defer { fitting -= 1 }
        let others = holes.map { Point(x: $0.fit.fitted.x, y: $0.fit.fitted.y) }
        let fit = await Self.fit(point, masking: others, in: measurement)
        holes.append(PhotoHole(fit, confirmed: true))
    }

    /// A hole moved by hand: it stays where it was put.
    func move(_ id: PhotoHole.ID, to point: Point) {
        guard let measurement, let index = holes.firstIndex(where: { $0.id == id }) else { return }
        holes[index].fit = measurement.manual(point)
        holes[index].confirmed = true
    }

    func remove(_ id: PhotoHole.ID) {
        guard let index = holes.firstIndex(where: { $0.id == id }) else { return }
        let hole = holes.remove(at: index)
        if hole.found != nil { removed.append(hole) }
    }

    func toggleFlag(_ id: PhotoHole.ID) {
        guard let index = holes.firstIndex(where: { $0.id == id }) else { return }
        holes[index].flagged.toggle()
    }

    func confirm(_ id: PhotoHole.ID) {
        guard let index = holes.firstIndex(where: { $0.id == id }) else { return }
        holes[index].confirmed = true
    }

    func confirmAll() {
        for index in holes.indices { holes[index].confirmed = true }
    }

    /// Saves the holes as a session of one series, dated when the photo was taken (else
    /// `date`), numbered as the strip lists them: each found hole where the finder put it,
    /// then moved by hand if it was; each hole put in by hand as a missed one; each found hole
    /// taken away as removed. Nil when the save failed, which leaves nothing behind.
    func save(in context: ModelContext, at date: Date) -> Series? {
        let stored = Session(date: self.date ?? date, caliber: caliber.diameter)
        context.insert(stored)
        let series = stored.addSeries()
        for hole in numbered {
            let shot: StoredShot
            if let found = hole.found {
                shot = series.add(found.shot, origin: .photo)
                shot.move(to: hole.fit.shot, at: date)
            } else {
                shot = series.addMissed(hole.fit.shot, at: date)
            }
            shot.flagged = hole.flagged
        }
        for hole in removed {
            if let found = hole.found { series.add(found.shot, origin: .photo).remove(at: date) }
        }
        return context.saveOrRollback() ? series : nil
    }

    @concurrent
    private nonisolated static func prepare(_ data: Data) async throws -> (PhotoSource, PhotoHint?) {
        let source = try PhotoSource(data, with: CIContext())
        return (source, findBlackDisk(in: source.raw))
    }

    @concurrent
    private nonisolated static func analyze(_ source: PhotoSource, hint: PhotoHint, caliber: Double) async throws
        -> (measurement: PhotoMeasurement, holes: [HoleFit], card: CGImage?) {
        let analysis = try PhotoAnalysis(source, hint: hint, caliber: caliber, with: CIContext())
        return (analysis.measurement, analysis.holes, analysis.measurement.rectified.card.cgImage())
    }

    @concurrent
    private nonisolated static func fit(_ point: Point, masking: [Point], in measurement: PhotoMeasurement) async -> HoleFit {
        measurement.fit([point], masking: masking).first ?? measurement.manual(point)
    }
}
