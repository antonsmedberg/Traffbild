import Foundation
import SwiftData
import TraffbildCore

/// A saved series: its holes (mm from the centre, x right, y up, each with its sd) and when it was shot.
@Model
final class SavedSeries {
    enum Source: String, Codable {
        case tapped
        case simulated
        case photo
        /// Followed through a recording.
        case recording
        /// Followed through the camera.
        case live
        case mixed
    }

    var date: Date
    /// Bullet diameter, mm.
    var caliber: Double
    var sourceRaw: String
    var shots: [Shot]

    init(date: Date, caliber: Double, source: Source, shots: [Shot]) {
        self.date = date
        self.caliber = caliber
        sourceRaw = source.rawValue
        self.shots = shots
    }

    var source: Source { Source(rawValue: sourceRaw) ?? .tapped }

    /// "Foto 28 okt.", for lists and exports.
    var title: String {
        let kind = switch source {
        case .tapped: "Serie"
        case .simulated: "Simulerad"
        case .photo: "Foto"
        case .recording: "Film"
        case .live: "Live"
        case .mixed: "Blandad"
        }
        return "\(kind) \(date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "sv_SE"))))"
    }
    var points: [Point] { shots.map(\.point) }
    var isCentreFire: Bool { caliber > 6 }

    /// The series total, counting each hole at its measured centre.
    var total: Int { shots.reduce(0) { $0 + scoreShot($1.point, caliber: caliber).value } }
}

/// A gun and the shooter holding it (SPEC v4), as kept on the phone.
@Model
final class Profile {
    var id: UUID
    var name: String
    var caliberRaw: String
    /// Extreme spread of a 5-shot group from a rest at 25 m, mm.
    var groupSize: Double
    /// The shooter's hold spread at 25 m, mm.
    var holdSigma: Double
    var aspect: Double
    var offsetX: Double
    var offsetY: Double
    var flyerRate: Double
    var created: Date

    init(name: String, caliber: Caliber, groupSize: Double, holdSigma: Double, aspect: Double = 1, offset: Point = .zero,
         flyerRate: Double = 0, created: Date = .now) {
        id = UUID()
        self.name = name
        caliberRaw = caliber.rawValue
        self.groupSize = groupSize
        self.holdSigma = holdSigma
        self.aspect = aspect
        offsetX = offset.x
        offsetY = offset.y
        self.flyerRate = flyerRate
        self.created = created
    }

    var caliber: Caliber {
        get { Caliber(rawValue: caliberRaw) ?? .twentyTwo }
        set { caliberRaw = newValue.rawValue }
    }

    var shooter: ShooterProfile {
        ShooterProfile(name: name, caliber: caliber, groupSize: groupSize, holdSigma: holdSigma, aspect: aspect,
                       offset: Point(x: offsetX, y: offsetY), flyerRate: flyerRate)
    }

    /// The two profiles a new install starts with.
    static func starters() -> [Profile] {
        [
            Profile(name: "Min .22", caliber: .twentyTwo, groupSize: 20, holdSigma: 26, aspect: 1.1, flyerRate: 0.03,
                    created: Date(timeIntervalSince1970: 0)),
            Profile(name: "Grovpistol 9 mm", caliber: .nineMillimetre, groupSize: 35, holdSigma: 30, aspect: 1.15,
                    offset: Point(x: 4, y: -6), flyerRate: 0.04, created: Date(timeIntervalSince1970: 1)),
        ]
    }
}

/// Keys for the few settings kept in UserDefaults.
enum SettingKey {
    static let activeProfile = "activeProfile"
    static let distance = "distance"
    /// The centre card on the board (`BoardSheet`).
    static let sheet = "sheet"
}

extension [Profile] {
    /// The profile the app shoots with: the chosen one, or the first.
    func active(_ id: String) -> Profile? {
        first { $0.id.uuidString == id } ?? first
    }
}
