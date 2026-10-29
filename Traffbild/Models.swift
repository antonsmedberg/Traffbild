import Foundation

/// Keys for the few settings kept in UserDefaults.
enum SettingKey {
    /// The calibre holes are drawn and scored with (`Caliber`).
    static let caliber = "caliber"
    /// The centre card on the board (`BoardSheet`).
    static let sheet = "sheet"
    /// Say each new shot aloud (`Bool`, off by default).
    static let speakScore = "speakScore"
    /// How far one click of the rear sight moves the hits at 25 m, mm (`Double`; 0 while unknown).
    static let clickMM = "clickMM"
    /// Shots in a series: 5 or 10 (`Int`).
    static let shotsPerSeries = "shotsPerSeries"
    /// Show each shot's training decimal beside its score (`Bool`, off by default).
    static let trainingDecimals = "trainingDecimals"
}
