import CoreImage
import Foundation
import Observation
import TraffbildCore

/// A hole found in or placed on the photo.
struct PhotoHole: Identifiable, Hashable {
    let id: UUID
    var fit: HoleFit
    var confirmed: Bool

    init(_ fit: HoleFit, confirmed: Bool) {
        id = UUID()
        self.fit = fit
        self.confirmed = confirmed
    }
}

/// One photo from picking to scored holes: the black disk found (or tapped), the card
/// straightened, the holes found and fitted, then confirmed, removed, added or moved.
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
    /// Holes being fitted after a tap.
    private(set) var fitting = 0
    private var source: PhotoSource?
    private var hint: PhotoHint?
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

    /// Reads the same photo again, for another calibre.
    func change(to caliber: Caliber) async {
        self.caliber = caliber
        guard let hint, phase == .scored else { return }
        phase = .reading
        do {
            try await analyze(hint)
        } catch {
            phase = .failed("Kunde inte läsa fotot igen.")
        }
    }

    private func analyze(_ hint: PhotoHint) async throws {
        guard let source else { return }
        let result = try await Self.analyze(source, hint: hint, caliber: caliber.diameter)
        self.hint = hint
        measurement = result.measurement
        card = result.card
        frameMM = result.measurement.rectified.frameMM
        holes = result.holes.map { PhotoHole($0, confirmed: false) }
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
        holes.removeAll { $0.id == id }
    }

    func confirm(_ id: PhotoHole.ID) {
        guard let index = holes.firstIndex(where: { $0.id == id }) else { return }
        holes[index].confirmed = true
    }

    func confirmAll() {
        for index in holes.indices { holes[index].confirmed = true }
    }

    func reset() {
        phase = .idle
        holes = []
        card = nil
        photo = nil
        source = nil
        hint = nil
        measurement = nil
        date = nil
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
