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

/// Keys for the few settings kept in UserDefaults.
enum SettingKey {
    /// The calibre holes are drawn and scored with (`Caliber`).
    static let caliber = "caliber"
    /// The centre card on the board (`BoardSheet`).
    static let sheet = "sheet"
}
