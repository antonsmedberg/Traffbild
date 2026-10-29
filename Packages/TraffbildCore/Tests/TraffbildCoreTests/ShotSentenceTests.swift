// A hole said in words: the direction from the centre and the sentence VoiceOver reads.

import Foundation
import Testing
@testable import TraffbildCore

@Suite("A hole said in words")
struct ShotSentenceTests {
    /// A point `distance` mm from the centre, `angle` degrees clockwise from 12.
    private func point(_ distance: Double, at angle: Double) -> Point {
        Point(x: distance * sin(angle * .pi / 180), y: distance * cos(angle * .pi / 180))
    }

    @Test("each of the eight directions, round its clock position",
          arguments: zip([0.0, 45, 90, 135, 180, 225, 270, 315],
                         ["högt", "högt till höger", "till höger", "lågt till höger", "lågt", "lågt till vänster", "till vänster",
                          "högt till vänster"]))
    func directions(angle: Double, words: String) {
        #expect(directionWords(point(60, at: angle)) == words)
        #expect(directionWords(point(60, at: angle + 20)) == words, "20 degrees clockwise is still the same direction")
    }

    @Test("an edge between two directions belongs to the one clockwise from it")
    func edges() {
        #expect(directionWords(point(60, at: 22.4)) == "högt")
        #expect(directionWords(point(60, at: 22.5)) == "högt till höger")
        #expect(directionWords(point(60, at: 337.4)) == "högt till vänster")
        #expect(directionWords(point(60, at: 337.5)) == "högt")
    }

    @Test("a hole as a sentence: its number, value, inner ten, the gauge check and where it sits")
    func sentences() {
        // .22, gauge radius 2,8 mm: 80 mm out is 77,2 mm past the gauge, a 7.
        let seven = Shot(point(80, at: 225))
        #expect(shotSentence(seven, caliber: 5.6, number: 7) == "Skott 7, 7, lågt till vänster")
        #expect(shotSentence(seven, caliber: 5.6) == "7, lågt till vänster", "as said when it lands")
        #expect(shotSentence(seven, caliber: 5.6, number: 7, flagged: true) == "Skott 7, 7, kontrollera med mall, lågt till vänster")
        // 5 mm out: an inner ten, which needs no direction.
        #expect(shotSentence(Shot(x: 3, y: 4), caliber: 5.6, number: 2) == "Skott 2, 10, inre tia")
        // The gauge's edge 50 µm outside the 8-line: a 7 to check.
        #expect(shotSentence(Shot(x: 77.85, y: 0), caliber: 5.6, number: 3) == "Skott 3, 7, kontrollera med mall, till höger")
        // Past the 1-ring: a miss.
        #expect(shotSentence(Shot(x: 0, y: -300), caliber: 5.6, number: 4) == "Skott 4, 0, lågt")
    }
}
