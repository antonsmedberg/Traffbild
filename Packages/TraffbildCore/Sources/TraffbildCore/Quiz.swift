// The learning quiz (SPEC v4): eight simulated shots with one hidden cause; the player
// picks it from four options and the answer says why.

import Foundation

public struct QuizRound: Sendable {
    public enum Cause: Sendable, Hashable {
        /// A poster fault that pulls most shots toward this sector.
        case sector(Int)
        /// The sight is off: the whole group is moved.
        case sight
        /// Nothing: only spread.
        case none

        /// Every cause the quiz can hide.
        public static let all: [Cause] = sectors.indices.map(Cause.sector) + [.sight, .none]

        /// The option's text.
        public var title: String {
            switch self {
            case .sector(let index): "Kl \(sectors[index].clock): \(sectors[index].causes[0].sv.lowercasedFirst)"
            case .sight: "Siktet är fel inställt"
            case .none: "Inget fel, bara spridning"
            }
        }
    }

    public static let shotCount = 8
    public static let sigmaRange = 14.0...24.0
    public static let moveRange = 25.0...40.0
    public static let faultProbability = 0.7

    public var shots: [Point]
    public var sigma: Double
    public var cause: Cause
    /// How far the fault pulls a shot, or the sight moves the group, mm.
    public var move: Double
    /// Where the sight moved the group, clock degrees.
    public var sightAngle: Double
    /// Four options, the right one among them.
    public var options: [Cause]

    public var answerIndex: Int { options.firstIndex(of: cause) ?? 0 }

    /// Why the answer is right, in plain words.
    public var explanation: String {
        switch cause {
        case .sector(let index):
            let sector = sectors[index]
            return "Ungefär sju skott av tio drogs mot kl \(sector.clock), resten satt runt mitten. Ett fel som kommer och går "
                + "drar ut skotten åt ett håll. Tavlan säger: \(sector.causes.map(\.sv.lowercasedFirst).joined(separator: "; "))."
        case .sight:
            return "Hela gruppen sitter samlad men flyttad \(Int(move.rounded())) mm mot kl \(clockReading(sightAngle)). "
                + "När alla skott flyttas lika är det siktet, inte avtryckningen."
        case .none:
            return "Skotten sprider jämnt runt mitten och inget håll sticker ut. Här finns inget fel att rätta, bara spridning att minska."
        }
    }

    /// A round drawn from `random`: sigma 14-24 mm; a poster sector (fault probability 0.7,
    /// pull 25-40 mm) six times in ten, a sight offset (whole group moved 25-40 mm) or
    /// nothing twice in ten each.
    public init(random: inout SeededRandom) {
        let sigma = random.next(in: Self.sigmaRange.lowerBound, Self.sigmaRange.upperBound)
        let move = random.next(in: Self.moveRange.lowerBound, Self.moveRange.upperBound)
        let sightAngle = random.next(in: 0, 360)
        let kind = random.next()
        let cause: Cause
        if kind < 0.6 {
            cause = .sector(min(sectors.count - 1, Int(random.next() * Double(sectors.count))))
        } else {
            cause = kind < 0.8 ? .sight : .none
        }
        var model = ShooterModel(sigma: sigma)
        switch cause {
        case .sector(let index):
            model.fault = .init(sector: index, probability: Self.faultProbability, distance: move)
        case .sight:
            let a = sightAngle * .pi / 180
            model.bias = Point(x: move * sin(a), y: move * cos(a))
        case .none:
            break
        }
        var shots: [Point] = []
        for _ in 0..<Self.shotCount { shots.append(simulateShot(model, &random)) }
        var others = Cause.all.filter { $0 != cause }
        var picked = [cause]
        while picked.count < 4 {
            picked.append(others.remove(at: min(others.count - 1, Int(random.next() * Double(others.count)))))
        }
        // Shuffle (Fisher-Yates on the seeded draws, so a seed always gives the same order).
        for i in stride(from: picked.count - 1, to: 0, by: -1) {
            picked.swapAt(i, min(i, Int(random.next() * Double(i + 1))))
        }
        self.sigma = sigma
        self.move = move
        self.sightAngle = sightAngle
        self.cause = cause
        self.shots = shots
        options = picked
    }
}

extension String {
    /// The first letter lower-cased, for a sentence that continues after a colon.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
