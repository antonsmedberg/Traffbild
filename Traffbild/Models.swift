import Foundation

/// Keys for the few settings kept in UserDefaults.
enum SettingKey {
    /// The calibre holes are drawn and scored with (`Caliber`).
    static let caliber = "caliber"
    /// The centre card on the board (`BoardSheet`).
    static let sheet = "sheet"
    /// Say each new shot aloud (`Bool`, off by default).
    static let speakScore = "speakScore"
}
