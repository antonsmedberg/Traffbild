// Export (SPEC "Data"): JSON with every series, its shots and their sd, and CSV with one
// row per shot.

import Foundation

public struct ExportedSeries: Sendable, Hashable, Codable {
    public var title: String
    public var date: Date
    /// Bullet diameter, mm.
    public var caliber: Double
    public var shots: [Shot]

    public init(title: String, date: Date, caliber: Double, shots: [Shot]) {
        self.title = title
        self.date = date
        self.caliber = caliber
        self.shots = shots
    }
}

/// Columns: series (1-based), date, shot (1-based), x_mm, y_mm, sd_mm, value.
public func exportCSV(_ series: [ExportedSeries]) -> String {
    let dates = ISO8601DateFormatter()
    var lines = ["series,date,shot,x_mm,y_mm,sd_mm,value"]
    for (s, entry) in series.enumerated() {
        for (k, shot) in entry.shots.enumerated() {
            let value = shot.score(caliber: entry.caliber).value
            lines.append([String(s + 1), dates.string(from: entry.date), String(k + 1), decimal(shot.x), decimal(shot.y), decimal(shot.sd),
                          String(value)].joined(separator: ","))
        }
    }
    return lines.joined(separator: "\n") + "\n"
}

/// Units: mm from the target centre, x right, y up; sd one standard deviation.
public func exportJSON(_ series: [ExportedSeries]) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(series)
}

private func decimal(_ value: Double) -> String {
    String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
}
