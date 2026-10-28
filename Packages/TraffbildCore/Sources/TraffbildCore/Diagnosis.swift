// Shot-group analysis (träffbildsanalys): the club poster's sectors and causes, the
// sight correction, and everything said about one group.

import Foundation

public struct Cause: Sendable, Hashable {
    public var sv: String
    public var en: String
    /// A sight-picture cause points the same way for both hands.
    public var literal: Bool

    init(_ sv: String, _ en: String, literal: Bool = false) {
        self.sv = sv
        self.en = en
        self.literal = literal
    }
}

/// One sector of the poster: edges in degrees clockwise from 12, as drawn on it.
public struct Sector: Sendable, Hashable {
    public var from: Double
    public var to: Double
    public var clock: String
    public var causes: [Cause]

    func contains(_ angle: Double) -> Bool {
        from < to ? angle >= from && angle < to : angle >= from || angle < to
    }
}

public enum Hand: String, Sendable, Codable, CaseIterable {
    case right
    case left
}

/// The nine sectors of the club poster "Träffbildsanalys - möjliga orsaker"
/// (Lunds Pistolklubb), for a right-handed shooter, with the causes in our own words.
public let sectors: [Sector] = [
    Sector(from: 338, to: 24, clock: "12", causes: [
        Cause("Siktpunkten ligger för nära det svarta", "Your aiming area sits too close to the black"),
        Cause("Vapnet dras bakåt när skottet går", "The pistol is pulled back as the shot breaks"),
        Cause("Kornet står högt – fokus har släppt riktmedlen", "Front sight held high – focus drifted off the sights", literal: true),
    ]),
    Sector(from: 24, to: 69, clock: "1–2", causes: [
        Cause("Handleden släpper i avfyringen", "The wrist relaxes as you fire"),
        Cause("Handflatan trycker mot kolven i avfyringen", "The palm pushes into the grip as you fire"),
        Cause("Tummen trycker mot vapnets sida", "The thumb presses against the side of the pistol"),
    ]),
    Sector(from: 69, to: 113, clock: "3", causes: [
        Cause("För hårt tumtryck", "Too much thumb pressure"),
        Cause("Tummen pekar för mycket nedåt", "The thumb points too far down"),
        Cause("Kornet står till höger – fokus har släppt riktmedlen", "Front sight to the right – focus drifted off the sights", literal: true),
    ]),
    Sector(from: 113, to: 160, clock: "4–5", causes: [
        Cause("Handleden släpper i skottögonblicket", "The wrist relaxes at the moment of the shot"),
        Cause("Du rycker av skottet", "You jerk the trigger"),
    ]),
    Sector(from: 160, to: 198, clock: "6", causes: [
        Cause("Kornet står lågt – fokus har släppt riktmedlen", "Front sight held low – focus drifted off the sights", literal: true),
        Cause("Slarvig siktbild", "A careless sight picture"),
        Cause("Koncentrationen brister", "Concentration lapses"),
    ]),
    Sector(from: 198, to: 223, clock: "7", causes: [
        Cause("Vapnet lutar åt vänster och mynningen sjunker", "The pistol cants left and the muzzle dips"),
        Cause("Du rycker av skottet", "You jerk the trigger"),
    ]),
    Sector(from: 223, to: 249, clock: "8", causes: [
        Cause("Pekfingret ligger för långt in på avtryckaren", "Too much finger on the trigger"),
        Cause("Pekfingret ligger an mot vapnets sida", "The trigger finger touches the side of the pistol"),
        Cause("Kornet står till vänster – fokus har släppt riktmedlen", "Front sight to the left – focus drifted off the sights", literal: true),
    ]),
    Sector(from: 249, to: 290, clock: "9", causes: [
        Cause("Vapnet dras bakåt i avfyringen", "The pistol is pulled back as you fire"),
        Cause("Armbågen släpper i skottögonblicket", "The elbow relaxes at the moment of the shot"),
        Cause("Pekfingret ligger för långt in på avtryckaren", "Too much finger on the trigger"),
    ]),
    Sector(from: 290, to: 338, clock: "10–11", causes: [
        Cause("Rekylrädsla – du förekommer rekylen", "Flinching – you anticipate the recoil"),
    ]),
]

/// Index of the poster sector that contains an angle (degrees clockwise from 12).
public func sectorIndex(_ angle: Double) -> Int {
    let a = (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    return sectors.firstIndex { $0.contains(a) } ?? 0
}

/// The middle of a sector, degrees clockwise from 12.
public func sectorCentre(_ index: Int) -> Double {
    let sector = sectors[index]
    let width = (sector.to - sector.from + 360).truncatingRemainder(dividingBy: 360)
    return (sector.from + width / 2).truncatingRemainder(dividingBy: 360)
}

/// Possible causes for hits in a direction. The poster is drawn for right-handed
/// shooters and says to mirror the hit picture for left-handed ones: a left-handed
/// shooter's grip and trigger causes are read in the mirrored sector, while a
/// sight-picture cause stays with the direction the hits actually went.
public func causesAt(_ angle: Double, hand: Hand = .right) -> (sector: Int, causes: [Cause]) {
    guard hand == .left else {
        let index = sectorIndex(angle)
        return (index, sectors[index].causes)
    }
    let mirrored = sectorIndex(360 - angle)
    let actual = sectorIndex(angle)
    return (mirrored, sectors[mirrored].causes.filter { !$0.literal } + sectors[actual].causes.filter(\.literal))
}

/// The sight change that moves the group centre onto the aiming point.
public struct SightCorrection: Sendable, Hashable {
    public enum Direction: String, Sendable { case right, left, up, down }

    public struct Move: Sendable, Hashable {
        public var mm: Double
        public var direction: Direction
        public var clicks: Int?
    }

    public var horizontal: Move
    public var vertical: Move
}

/// The rear sight moves the way the hits should go, so a group high and right needs the
/// rear sight down and to the left. `clickMM` is how far one click moves the hits at the
/// shooting distance; without it the clicks stay nil.
public func sightCorrection(_ mpi: Point, clickMM: Double? = nil) -> SightCorrection {
    let right = -mpi.x
    let up = -mpi.y
    func clicks(_ mm: Double) -> Int? {
        guard let clickMM, clickMM > 0 else { return nil }
        return Int(jsRound(abs(mm) / clickMM))
    }
    return SightCorrection(horizontal: .init(mm: abs(right), direction: right >= 0 ? .right : .left, clicks: clicks(right)),
                           vertical: .init(mm: abs(up), direction: up >= 0 ? .up : .down, clicks: clicks(up)))
}

/// Everything said about one group.
public struct Diagnosis: Sendable {
    public struct Group: Sendable {
        public var clock: String
        public var from: String
        public var to: String
        public var sector: Int
        public var causes: [Cause]
    }

    public struct FlyerCause: Sendable {
        public var flyer: Flyer
        public var clock: String
        public var sector: Int
        public var causes: [Cause]
    }

    public var stats: GroupStats
    public var centre: CentreTest
    /// The poster's causes, only when the centre sits off the aiming point beyond chance.
    public var group: Group?
    public var sight: SightCorrection?
    public var flyers: [FlyerCause]
}

/// Scores and shape; whether the centre sits off the aiming point beyond chance and, only
/// then, the poster's causes for that direction and the sight change; and statistical
/// flyers with the causes for where they went.
public func diagnose(_ shots: [Point], caliber: Double, hand: Hand = .right, clickMM: Double? = nil) -> Diagnosis {
    let stats = groupStats(shots, caliber: caliber)
    let centre = centreTest(shots)
    var group: Diagnosis.Group?
    var sight: SightCorrection?
    if centre.significant, let direction = centre.direction, let mpi = stats.mpi {
        let found = causesAt(direction.angle, hand: hand)
        group = Diagnosis.Group(clock: clockLabel(direction.angle), from: clockLabel(direction.from), to: clockLabel(direction.to),
                                sector: found.sector, causes: found.causes)
        sight = sightCorrection(mpi, clickMM: clickMM)
    }
    let flyers = flyerTest(shots).map { flyer in
        let angle = clockAngle(shots[flyer.index])
        let found = causesAt(angle, hand: hand)
        return Diagnosis.FlyerCause(flyer: flyer, clock: clockLabel(angle), sector: found.sector, causes: found.causes)
    }
    return Diagnosis(stats: stats, centre: centre, group: group, sight: sight, flyers: flyers)
}
