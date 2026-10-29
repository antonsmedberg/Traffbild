// A hole said in words, for VoiceOver and for the score read aloud (docs/MVP.md,
// "Accessibility": each shot as a sentence, "Shot 7, nine, low left").

import Foundation

/// The eight directions from the centre, each 45 degrees wide round its clock position,
/// clockwise from 12.
private let directions = ["högt", "högt till höger", "till höger", "lågt till höger", "lågt", "lågt till vänster", "till vänster",
                          "högt till vänster"]

/// Where a point sits from the centre, in words: "lågt till vänster" round 7.30. An edge
/// between two directions belongs to the one clockwise from it.
public func directionWords(_ point: Point) -> String {
    directions[Int((clockAngle(point) + 22.5) / 45) % directions.count]
}

/// A hole as a sentence: "Skott 7, 9, lågt till vänster". An inner ten needs no direction
/// ("Skott 2, 10, inre tia"), and a hole to check says so, whether the gauge check or the
/// shooter flagged it ("Skott 3, 7, kontrollera med mall, till höger"). Without a number it is
/// what is said as a shot lands: "9, lågt till vänster".
public func shotSentence(_ shot: Shot, caliber: Double, number: Int? = nil, flagged: Bool = false) -> String {
    let score = shot.scored(caliber: caliber)
    var words = number.map { ["Skott \($0)"] } ?? []
    words.append("\(score.value)")
    if score.innerTen { words.append("inre tia") }
    if score.checkWithGauge || flagged { words.append("kontrollera med mall") }
    if !score.innerTen { words.append(directionWords(shot.point)) }
    return words.joined(separator: ", ")
}
