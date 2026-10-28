// The golden values of web/core.test.mjs, test for test, with the same tolerances and
// the same seeded draws.

import Foundation
import Testing
@testable import TraffbildCore

func close(_ actual: Double, _ expected: Double, _ tolerance: Double = 1e-9, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(actual - expected) <= tolerance, "\(actual) is not within \(tolerance) of \(expected)", sourceLocation: sourceLocation)
}

func roundGroup(_ random: inout SeededRandom, _ n: Int, _ sigma: Double, centre: Point = .zero) -> [Point] {
    (0..<n).map { _ in
        let x = centre.x + sigma * random.normal()
        let y = centre.y + sigma * random.normal()
        return Point(x: x, y: y)
    }
}

@Suite("Golden values from core.test.mjs")
struct CoreGoldenTests {
    @Test("rings run from 25 mm (10) to 250 mm (1)")
    func rings() {
        #expect(ringRadius(10) == 25)
        #expect(ringRadius(1) == 250)
    }

    @Test("the score check says how close a hole sits to its lines")
    func scoreCheck() throws {
        let touching = edgeMargins(Point(x: 52.79, y: 0), caliber: 5.6)
        #expect(touching.value == 9)
        close(try #require(touching.margin), 0.01)
        let ten = edgeMargins(Point(x: 0, y: 27.79), caliber: 5.6)
        #expect(ten.value == 10)
        close(try #require(ten.margin), 0.01)
        #expect(ten.toNext == nil)
        let short = edgeMargins(Point(x: 0, y: 27.9), caliber: 5.6)
        #expect(short.value == 9)
        close(try #require(short.toNext), 0.1)
        let centreFire = edgeMargins(Point(x: 60, y: 0), caliber: 9.0)
        #expect(centreFire.value == 8)
        close(try #require(centreFire.margin), 19.825)
        close(try #require(centreFire.toNext), 5.175)
        let miss = edgeMargins(Point(x: 0, y: 260), caliber: 5.6)
        #expect(miss.value == 0)
        #expect(miss.margin == nil)
        close(try #require(miss.toNext), 7.2)
    }

    @Test("a hole that touches the line scores the higher ring")
    func touchingTheLine() {
        #expect(scoreShot(Point(x: 52.79, y: 0), caliber: 5.6).value == 9)
        #expect(scoreShot(Point(x: 52.81, y: 0), caliber: 5.6).value == 8)
        #expect(scoreShot(Point(x: 54.5, y: 0), caliber: 9.0).value == 9)
        #expect(scoreShot(Point(x: 54.8, y: 0), caliber: 9.0).value == 9)  // the 9.65 mm centre-fire gauge, not the 9.0 mm bullet
        #expect(scoreShot(Point(x: 0, y: 15.3), caliber: 5.6).innerTen)
        #expect(!scoreShot(Point(x: 0, y: 15.31), caliber: 5.6).innerTen)
        #expect(scoreShot(Point(x: 0, y: 300), caliber: 5.6).value == 0)
    }

    @Test("clock directions read like a clock face")
    func clockDirections() {
        #expect(clockAngle(Point(x: 0, y: 1)) == 0)
        #expect(clockAngle(Point(x: 1, y: 0)) == 90)
        #expect(clockAngle(Point(x: -1, y: 0)) == 270)
        #expect(clockLabel(135) == "4:30")
        #expect(clockLabel(355) == "12:00")
    }

    @Test("special functions match published tables")
    func specialFunctions() {
        close(Special.erf(0.5), 0.5204998778, 2e-7)
        close(Special.erf(2), 0.9953222650, 2e-7)
        close(Special.fQuantile(0.95, 2, 3), 9.5521, 1e-3)
        close(Special.fQuantile(0.95, 2, 8), 4.4590, 1e-3)
        close(Special.fQuantile(0.99, 2, 6), 10.925, 1e-2)
        close(Special.chi2Quantile(0.95, 2), 5.9915, 1e-3)
        close(Special.chi2Quantile(0.975, 8), 17.5345, 1e-3)
        close(Special.chi2Quantile(0.025, 8), 2.1797, 1e-3)
        close(Special.fCdf(Special.fQuantile(0.9, 3, 17), 3, 17), 0.9, 1e-9)
    }

    @Test("the chance of landing in a circle matches closed forms and simulation")
    func landingInACircle() {
        // Centred round spread: P(|X| <= R) = 1 - exp(-R² / 2 sigma²).
        for (sigma, radius) in [(10.0, 5.0), (10, 25), (30, 60), (3, 1)] {
            close(riceCdf(0, sigma, radius), 1 - exp(-(radius * radius) / (2 * sigma * sigma)), 2e-6)
        }
        // The general (elliptical) path agrees with the round one on a nearly round spread.
        for (mu, sigma, radius) in [(Point(x: 30, y: -10), 12.0, 28.0), (Point(x: 0, y: 80), 25, 50), (Point(x: 5, y: 5), 40, 150)] {
            let general = discProbability(mu, Covariance(xx: sigma * sigma * 1.000001, xy: 0, yy: sigma * sigma), radius)
            close(general, riceCdf(hypot(mu.x, mu.y), sigma, radius), 1e-5)
        }
        // A tilted elliptical spread against 200 000 draws (within 4 standard errors).
        let mu = Point(x: 20, y: -15)
        let (sx, sy, rho) = (30.0, 15.0, 0.4)
        let cov = Covariance(xx: sx * sx, xy: rho * sx * sy, yy: sy * sy)
        var random = SeededRandom(seed: 3)
        var inside = 0
        let draws = 200_000
        for _ in 0..<draws {
            let z1 = random.normal()
            let z2 = random.normal()
            let x = mu.x + sx * z1
            let y = mu.y + sy * (rho * z1 + (1 - rho * rho).squareRoot() * z2)
            if hypot(x, y) <= 40 { inside += 1 }
        }
        let p = discProbability(mu, cov, 40)
        close(p, Double(inside) / Double(draws), 4 * (p * (1 - p) / Double(draws)).squareRoot())
    }

    @Test("exact score distributions are proper and agree with simulation")
    func exactDistributions() {
        let model = ShooterModel(sigma: 28, aspect: 1.3, bias: Point(x: 12, y: -6), flyerRate: 0.05,
                                 fault: .init(sector: 1, probability: 0.2, distance: 30))
        let exact = scoreDistribution(model, caliber: 5.6)
        close(exact.single.reduce(0, +), 1, 1e-9)
        close(exact.total.reduce(0, +), 1, 1e-9)
        close(exact.mean, 5 * exact.single.enumerated().reduce(0) { $0 + $1.element * Double($1.offset) }, 1e-9)
        let simulated = simulateSeries(model, caliber: 5.6, series: 40000, seed: 9)
        close(exact.mean, simulated.mean, 4 * exact.sd / 40000.0.squareRoot())
        #expect(scoreDistribution(ShooterModel(sigma: 0), caliber: 5.6).mean == 50)
        let curve = expectedByScatter(ShooterModel(sigma: 1), caliber: 9, sigmas: [5, 10, 20, 40, 80])
        for i in 1..<curve.count {
            #expect(curve[i].mean < curve[i - 1].mean, "more spread never scores more")
        }
    }

    @Test("a measured hole on a line is a coin toss, one well inside is certain")
    func measuredHoles() {
        let edge = measuredScore(Point(x: ringRadius(9) + 2.8, y: 0), caliber: 5.6, sd: 0.4)
        close(edge.pmf[9], 0.5, 0.01)
        close(edge.pmf[8], 0.5, 0.01)
        #expect(edge.doubtful)
        let clear = measuredScore(Point(x: 35, y: 10), caliber: 5.6, sd: 0.4)
        #expect(clear.value == 9)
        #expect(!clear.doubtful)
        #expect(clear.alternatives == [9])
    }

    @Test("group statistics of a hand-computed group")
    func handComputedGroup() throws {
        let stats = groupStats([Point(x: 10, y: 0), Point(x: -10, y: 0), Point(x: 0, y: 10), Point(x: 0, y: -10)], caliber: 5.6)
        #expect(stats.mpi == Point(x: 0, y: 0))
        #expect(stats.extremeSpread == 20)
        #expect(stats.meanRadius == 10)
        close(try #require(stats.sigma), (400.0 / 6).squareRoot())
        close(try #require(stats.cov).xx, 200.0 / 3)
        close(try #require(stats.cov).xy, 0)
        let interval = try #require(stats.sigmaInterval)
        #expect(interval.low < interval.sigma && interval.sigma < interval.high)
        #expect(stats.total == 40)
    }

    @Test("the centre test holds its 5 % false-alarm rate and finds real offsets")
    func centreTestRates() throws {
        var random = SeededRandom(seed: 11)
        for n in [5, 12] {
            var alarms = 0
            let trials = 3000
            for _ in 0..<trials where centreTest(roundGroup(&random, n, 20)).significant { alarms += 1 }
            close(Double(alarms) / Double(trials), 0.05, 0.015)
        }
        let tight = [Point(x: 31, y: 30), Point(x: 29, y: 30), Point(x: 30, y: 31), Point(x: 30, y: 29), Point(x: 30, y: 30)]
        let result = centreTest(tight)
        #expect(result.significant)
        let direction = try #require(result.direction)
        #expect(direction.from < 45 && direction.to > 45)
        #expect(centreTest(Array(tight.prefix(2))).kind == .tooFew)
    }

    @Test("the spread interval covers the true spread about 95 % of the time")
    func spreadIntervalCoverage() throws {
        var random = SeededRandom(seed: 5)
        var covered = 0
        let trials = 3000
        for _ in 0..<trials {
            let interval = try #require(groupStats(roundGroup(&random, 5, 15), caliber: 5.6).sigmaInterval)
            if interval.low <= 15 && 15 <= interval.high { covered += 1 }
        }
        close(Double(covered) / Double(trials), 0.95, 0.015)
        close(spreadInterval(400, dof: 8).sigma, 50.0.squareRoot())
    }

    @Test("flyers: rare false alarms, a real flyer is found")
    func flyers() {
        var random = SeededRandom(seed: 17)
        var alarms = 0
        let trials = 2000
        for _ in 0..<trials where !flyerTest(roundGroup(&random, 5, 20)).isEmpty { alarms += 1 }
        #expect(Double(alarms) / Double(trials) <= 0.06, "false alarms \(Double(alarms) / Double(trials))")
        let flyers = flyerTest([Point(x: 2, y: 1), Point(x: -3, y: 2), Point(x: 1, y: -2), Point(x: -1, y: 3), Point(x: -40, y: -40)])
        #expect(flyers.map(\.index) == [4])
    }

    @Test("the Rayleigh test sees a lean, not an even spread")
    func rayleigh() throws {
        var random = SeededRandom(seed: 23)
        var alarms = 0
        for _ in 0..<2000 where rayleighTest(roundGroup(&random, 10, 30)).p < 0.05 { alarms += 1 }
        close(Double(alarms) / 2000, 0.05, 0.02)
        let leaning = (0..<10).map { Point(x: 40 + Double($0), y: 35 - 2 * Double($0)) }
        let result = rayleighTest(leaning)
        #expect(result.p < 0.001)
        let direction = try #require(result.direction)
        #expect(direction > 49 && direction < 71, "direction \(direction)")
    }

    @Test("every direction falls in exactly one poster sector, at the edges read off the poster")
    func posterSectors() {
        for a in stride(from: 0.0, to: 360, by: 0.25) {
            #expect(sectors.filter { $0.contains(a) }.count == 1, "angle \(a)")
        }
        #expect(sectorIndex(338) == 0)
        #expect(sectorIndex(24) == 1)
        #expect(sectorIndex(-90) == 7)
        close(sectorCentre(0), 1)
    }

    @Test("a left-handed shooter reads grip causes mirrored but sight causes as they lie")
    func leftHanded() {
        let left = causesAt(90, hand: .left)
        #expect(left.sector == 7)
        let english = left.causes.map(\.en)
        #expect(english.contains("The pistol is pulled back as you fire"))
        #expect(english.contains("Front sight to the right – focus drifted off the sights"))
        #expect(!english.contains("Too much thumb pressure"))
    }

    @Test("the rear sight moves the way the hits should go")
    func rearSight() {
        let correction = sightCorrection(Point(x: 20, y: -30), clickMM: 5)
        #expect(correction.horizontal == .init(mm: 20, direction: .left, clicks: 4))
        #expect(correction.vertical == .init(mm: 30, direction: .up, clicks: 6))
    }

    @Test("a tight group low and right names the 4-5 sector with its interval and a flyer")
    func lowAndRight() throws {
        let result = diagnose([Point(x: 36, y: -34), Point(x: 33, y: -37), Point(x: 37, y: -36), Point(x: 34, y: -33), Point(x: 35, y: -35)],
                              caliber: 5.6)
        #expect(result.centre.significant)
        let group = try #require(result.group)
        #expect(group.sector == 3)
        #expect(group.clock == "4:30")
        #expect(result.sight?.horizontal.direction == .left)
        let flyer = diagnose([Point(x: 2, y: 1), Point(x: -3, y: 2), Point(x: 1, y: -2), Point(x: -1, y: 3), Point(x: -40, y: -40)], caliber: 5.6)
        let first = try #require(flyer.flyers.first)
        #expect(first.flyer.index == 4)
        #expect(first.sector == 6)
    }

    @Test("the heat map is a density, and its contours hold the stated share of the shots")
    func heatMap() {
        let grid = heatGrid([Point(x: 0, y: 0)], half: 130, cell: 1, bandwidth: 10)
        close(grid.values.reduce(0, +), 1, 1e-3)
        var random = SeededRandom(seed: 31)
        let shots = roundGroup(&random, 40, 25)
        let shotGrid = heatGrid(shots, half: 130, cell: 2)
        let levels = hitLevels(shotGrid, shots)
        let h2 = 2 * shotGrid.bandwidth * shotGrid.bandwidth
        func density(_ p: Point) -> Double {
            shots.reduce(0) { $0 + exp(-((p.x - $1.x) * (p.x - $1.x) + (p.y - $1.y) * (p.y - $1.y)) / h2) } / (.pi * h2 * Double(shots.count))
        }
        for (i, share) in [0.5, 0.8, 0.95].enumerated() {
            let inside = Double(shots.filter { density($0) >= levels[i] }.count) / Double(shots.count)
            #expect(inside >= share && inside < share + 0.05, "\(inside) of the shots inside the \(share) contour")
        }
    }

    @Test("simulation repeats per seed, and draws follow the model")
    func seededSimulation() throws {
        var a = SeededRandom(seed: 42)
        var b = SeededRandom(seed: 42)
        for _ in 0..<5 { #expect(a.next() == b.next()) }
        var random = SeededRandom(seed: 8)
        let shots = (0..<20000).map { _ in simulateShot(ShooterModel(sigma: 20, aspect: 2), &random) }
        let stats = groupStats(shots, caliber: 5.6)
        close(try #require(stats.sigma), 20, 0.4)
        close(try #require(stats.sdY) / (try #require(stats.sdX)), 2, 0.05)
    }

    @Test("the fitted spread ignores how far apart the series sit")
    func fittedSpread() throws {
        let one = [Point(x: 10, y: 0), Point(x: -10, y: 0), Point(x: 0, y: 10), Point(x: 0, y: -10)]
        let two = one.map { Point(x: $0.x + 40, y: $0.y + 20) }
        let model = try #require(fitModel([one, two]))
        close(model.sigma, (400.0 / 6).squareRoot())
        close(model.bias.x, 20)
        close(model.aspect, 1)
    }
}
