// The SPEC v4 additions: plain verdicts, profiles, distance, the progress forecast and
// the quiz; plus the pooled centre test, the flyer verdict and export.

import Foundation
import Testing
@testable import TraffbildCore

@Suite("SPEC v4 and the rest of the shared rules")
struct V4Tests {
    @Test("p-values become three plain words", arguments: [
        (0.0001, Verdict.sure), (0.0099, .sure), (0.01, .likely), (0.049, .likely), (0.05, .nothingSure), (0.6, .nothingSure),
    ])
    func verdicts(p: Double, verdict: Verdict) {
        #expect(Verdict(p: p) == verdict)
    }

    @Test("the words read as in SPEC.md")
    func verdictWords() {
        #expect(Verdict.allCases.map(\.word) == ["Säker", "Trolig", "Inget säkert"])
    }

    @Test("5 and 10 shots from a round normal group spread 3.063 and 3.813 sigma (seeded Monte Carlo, 200 000 groups)",
          arguments: [(5, ShooterProfile.extremeSpreadOfFive), (10, ShooterProfile.extremeSpreadOfTen)])
    func extremeSpread(shots: Int, expected: Double) {
        var random = SeededRandom(seed: 2026)
        let groups = 200_000
        var sum = 0.0
        var group = [Point](repeating: .zero, count: shots)
        for _ in 0..<groups {
            for k in 0..<shots {
                let x = random.normal()
                group[k] = Point(x: x, y: random.normal())
            }
            var widest = 0.0
            for i in 0..<shots {
                for j in (i + 1)..<shots { widest = max(widest, hypot(group[i].x - group[j].x, group[i].y - group[j].y)) }
            }
            sum += widest
        }
        close(sum / Double(groups), expected, 0.01)
    }

    @Test("a profile adds the gun's spread to the hold's")
    func profileSigma() {
        let profile = ShooterProfile(name: "Test", caliber: .twentyTwo, groupSize: 30.63, holdSigma: 20)
        close(profile.gunSigma, 10)
        close(profile.sigma, 500.0.squareRoot())
        close(profile.model().sigma, profile.sigma)
    }

    @Test("50 m doubles the spread and the offset, and its points are exact")
    func distance() {
        let profile = ShooterProfile(name: "Test", caliber: .nineMillimetre, groupSize: 40, holdSigma: 25, aspect: 1.2,
                                     offset: Point(x: 6, y: -4), flyerRate: 0.04)
        let far = profile.model(distance: 50)
        close(far.sigma, 2 * profile.sigma)
        #expect(far.bias == Point(x: 12, y: -8))
        let byHand = ShooterModel(sigma: 2 * profile.sigma, aspect: 1.2, bias: Point(x: 12, y: -8), flyerRate: 0.04)
        close(scoreDistribution(far, caliber: 9).mean, scoreDistribution(byHand, caliber: 9).mean)
        #expect(scoreDistribution(far, caliber: 9).mean < scoreDistribution(profile.model(), caliber: 9).mean)
    }

    @Test("what gains points: nothing from centring a centred group, something from a steadier hold, largest first")
    func gains() throws {
        let profile = ShooterProfile(name: "Test", caliber: .twentyTwo, groupSize: 25, holdSigma: 30)
        let gains = pointGains(profile)
        #expect(gains.map(\.points) == gains.map(\.points).sorted(by: >))
        close(try #require(gains.first { $0.change == .centred }).points, 0)
        close(try #require(gains.first { $0.change == .noFlyers }).points, 0)
        #expect(try #require(gains.first { $0.change == .steadierHold }).points > 0)
        #expect(try #require(gains.first { $0.change == .tighterGun }).points > 0)
    }

    @Test("Student's t quantiles match published tables", arguments: [(0.9, 2.0, 1.886), (0.9, 10.0, 1.372), (0.975, 5.0, 2.571)])
    func studentT(p: Double, dof: Double, expected: Double) {
        close(Special.studentTQuantile(p, dof), expected, 1e-3)
    }

    /// Four shots whose own spread is exactly `sigma`: ±a on both axes round `centre`.
    func series(sigma: Double, centre: Point = .zero, day: Double) -> DatedSeries {
        let a = sigma / (2.0 / 3).squareRoot()
        let shots = [Point(x: a, y: 0), Point(x: -a, y: 0), Point(x: 0, y: a), Point(x: 0, y: -a)]
            .map { Point(x: $0.x + centre.x, y: $0.y + centre.y) }
        return DatedSeries(date: Date(timeIntervalSince1970: 1_800_000_000 + day * 86400), shots: shots)
    }

    @Test("the forecast says what it still needs")
    func forecastNeeds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        if case .needsMore(let more, let days, let weeks) = progressForecast([series(sigma: 20, day: 0), series(sigma: 19, day: 1)], caliber: 5.6, calendar: calendar) {
            #expect(more == 2)
            #expect(days == 0)
            #expect(weeks == 0)
        } else {
            Issue.record("two series made a forecast")
        }
        let sameDay = (0..<5).map { series(sigma: 20, day: Double($0) * 0.01) }
        if case .needsMore(let more, let days, _) = progressForecast(sameDay, caliber: 5.6, calendar: calendar) {
            #expect(more == 0)
            #expect(days == 1)
        } else {
            Issue.record("one day made a forecast")
        }
        let tooFewShots = DatedSeries(date: .now, shots: [Point(x: 1, y: 1), Point(x: -1, y: -1)])
        if case .needsMore(let more, _, _) = progressForecast([tooFewShots], caliber: 5.6, calendar: calendar) {
            #expect(more == 4)
        } else {
            Issue.record("a two-shot series counted")
        }
        // Enough series on two days, but a day apart: no span to carry a trend 12 weeks.
        let twoDays = [series(sigma: 30, day: 0), series(sigma: 30, day: 0), series(sigma: 20, day: 1), series(sigma: 20, day: 1)]
        if case .needsMore(let more, let days, let weeks) = progressForecast(twoDays, caliber: 5.6, calendar: calendar) {
            #expect(more == 0)
            #expect(days == 0)
            #expect(weeks == 2)
        } else {
            Issue.record("a day's span made a forecast")
        }
    }

    @Test("Student t matches the table, and the forecast follows a real trend (core.test.mjs)")
    func forecastGolden() throws {
        close(Special.studentTQuantile(0.9, 3), 1.6377, 1e-3)
        close(Special.studentTQuantile(0.9, 10), 1.3722, 1e-3)
        close(Special.studentTQuantile(0.1, 10), -1.3722, 1e-3)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var random = SeededRandom(seed: 13)
        let start = try Date("2026-09-01T10:00:00Z", strategy: .iso8601)
        let day = 86400.0
        // Twenty series of ten shots, spread shrinking 8 % a week: a trend the fit must find.
        let list = (0..<20).map { i in
            DatedSeries(date: start.addingTimeInterval(Double(i) * 7 * day), shots: roundGroup(&random, 10, 60 * pow(0.92, Double(i))))
        }
        guard case .trend(let result) = progressForecast(list, caliber: 5.6, calendar: calendar) else {
            Issue.record("no trend from twenty weekly series")
            return
        }
        #expect(result.weeklyChange < 0, "a shrinking spread is found")
        let four = try #require(result.steps.first { $0.weeksAhead == 4 })
        let truth = 60 * pow(0.92, 23.0)
        #expect(four.sigmaLow < truth && truth < four.sigmaHigh * 1.5, "\(truth) near \(four.sigmaLow)-\(four.sigmaHigh)")
        #expect(four.pointsLow <= four.points && four.points <= four.pointsHigh)
        // The same draws through web/core.js give these numbers.
        close(result.weeklyChange, -0.0730076512379497, 1e-9)
        close(four.sigma, 9.29642604368937, 1e-9)
        close(four.sigmaLow, 7.22183397041115, 1e-9)
        close(four.sigmaHigh, 11.9669792382205, 1e-9)
        close(four.points, 49.9428336315631, 1e-6)
        if case .needsMore(let more, let days, let weeks) = progressForecast(Array(list.prefix(3)), caliber: 5.6, calendar: calendar) {
            #expect(more == 1 && days == 0 && weeks == 0)
        } else {
            Issue.record("three series made a forecast")
        }
        // Ten days of data: too short a span for any forecast.
        let daily = list.prefix(5).enumerated().map { i, entry in
            DatedSeries(date: start.addingTimeInterval(Double(i) * 2 * day), shots: entry.shots)
        }
        if case .trend = progressForecast(daily, caliber: 5.6, calendar: calendar) {
            Issue.record("ten days made a forecast")
        }
        #expect(result.steps.map(\.weeksAhead) == [2, 4, 8, 12])
    }

    @Test("a steady trend is found, carried forward with a band, and turned into points")
    func forecastTrend() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // The spread shrinks 5 % a week, with a little scatter round the trend.
        let wobble = [1.03, 0.97, 1.02, 0.99, 1.0, 0.98]
        let list = wobble.enumerated().map { week, k in
            series(sigma: 30 * pow(0.95, Double(week)) * k, centre: Point(x: 5, y: -3), day: 7 * Double(week))
        }
        guard case .trend(let trend) = progressForecast(list, caliber: 5.6, calendar: calendar) else {
            Issue.record("no trend from six series on six days")
            return
        }
        #expect(trend.observations.count == 6)
        #expect(trend.dof == 4)
        close(trend.weeklyChange, -0.05, 0.02)
        close(trend.observations[0].sigma, 30 * 1.03, 1e-9)
        // Five weeks of data: only the horizons it reaches back to.
        #expect(trend.steps.map(\.weeksAhead) == [2, 4])
        for step in trend.steps {
            #expect(step.sigmaLow < step.sigma && step.sigma < step.sigmaHigh)
            #expect(step.pointsLow < step.points && step.points < step.pointsHigh)
            close(step.points, scoreDistribution(ShooterModel(sigma: step.sigma), caliber: 5.6).mean)
        }
        // Further ahead: a tighter spread on the trend, and a wider band.
        let (first, last) = (try #require(trend.steps.first), try #require(trend.steps.last))
        #expect(last.sigma < first.sigma)
        #expect(last.sigmaHigh / last.sigmaLow > first.sigmaHigh / first.sigmaLow)
    }

    @Test("a quiz round is the same for a seed and always holds its answer", arguments: [1, 7, 42, 99, 1234] as [UInt32])
    func quizRound(seed: UInt32) {
        var a = SeededRandom(seed: seed)
        var b = SeededRandom(seed: seed)
        let round = QuizRound(random: &a)
        let again = QuizRound(random: &b)
        #expect(round.shots == again.shots)
        #expect(round.options == again.options)
        #expect(round.shots.count == 8)
        #expect(round.options.count == 4)
        #expect(Set(round.options).count == 4)
        #expect(round.options.filter { $0 == round.cause }.count == 1)
        #expect(round.options[round.answerIndex] == round.cause)
        #expect(QuizRound.sigmaRange.contains(round.sigma))
        #expect(QuizRound.moveRange.contains(round.move))
        #expect(!round.explanation.isEmpty)
    }

    @Test("the quiz hides every kind of cause, and a sight error moves the whole group")
    func quizCauses() {
        var random = SeededRandom(seed: 5)
        var kinds: Set<String> = []
        var sightRounds = 0
        for _ in 0..<300 {
            let round = QuizRound(random: &random)
            switch round.cause {
            case .sector: kinds.insert("sector")
            case .none: kinds.insert("none")
            case .sight:
                kinds.insert("sight")
                sightRounds += 1
                let middle = Point(x: round.shots.map(\.x).reduce(0, +) / 8, y: round.shots.map(\.y).reduce(0, +) / 8)
                let a = round.sightAngle * .pi / 180
                // The group's centre is within 3 standard errors of the moved aim.
                let error = hypot(middle.x - round.move * sin(a), middle.y - round.move * cos(a))
                #expect(error < 3 * round.sigma / 8.0.squareRoot() * 1.5)
            }
        }
        #expect(kinds == ["sector", "sight", "none"])
        #expect(sightRounds > 30)
    }

    @Test("pooled series are tested on their centres")
    func pooledCentre() throws {
        let offset = [Point(x: 30, y: 30), Point(x: 34, y: 27), Point(x: 28, y: 33)]
        let list = offset.map { c in [Point(x: c.x + 15, y: c.y), Point(x: c.x - 15, y: c.y), Point(x: c.x, y: c.y + 15), Point(x: c.x, y: c.y - 15)] }
        let pooled = pooledCentreTest(list)
        #expect(pooled.series == 3)
        #expect(pooled.significant)
        #expect(pooled.prediction == nil)
        #expect(pooledCentreTest(Array(list.prefix(2))).kind == .tooFew)
        // A one-shot series has no centre to speak of and is left out.
        #expect(pooledCentreTest(Array(list.prefix(2)) + [[Point(x: 1, y: 1)]]).kind == .tooFew)
    }

    @Test("the flyer verdict flags exactly what the flyer test flags")
    func flyerVerdict() throws {
        var random = SeededRandom(seed: 77)
        for _ in 0..<500 {
            let group = roundGroup(&random, 5, 20)
            let p = try #require(flyerP(group))
            #expect((p < 0.05) == !flyerTest(group).isEmpty)
        }
        let p = try #require(flyerP([Point(x: 2, y: 1), Point(x: -3, y: 2), Point(x: 1, y: -2), Point(x: -1, y: 3), Point(x: -40, y: -40)]))
        #expect(Verdict(p: p) != .nothingSure)
        #expect(flyerP([Point(x: 1, y: 1)]) == nil)
    }

    @Test("export writes one CSV row per shot and JSON that reads back")
    func export() throws {
        let series = [ExportedSeries(title: "Bana 19", date: Date(timeIntervalSince1970: 1_800_000_000), caliber: 5.6,
                                     shots: [Shot(x: -20.1, y: 18.56, sd: 0.39), Shot(x: 0.33, y: 16.17, sd: 0.44)])]
        let csv = exportCSV(series).split(separator: "\n")
        #expect(csv.first == "series,date,shot,x_mm,y_mm,sd_mm,value")
        #expect(csv.count == 3)
        #expect(csv[1].hasSuffix(",1,-20.10,18.56,0.39,10"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode([ExportedSeries].self, from: exportJSON(series)) == series)
    }

    @Test("the score check reads as one plain sentence about the nearest line", arguments: [
        (Point(x: 52.79, y: 0), 5.6, "Rör 9-linjen"),
        (Point(x: 0, y: 27.79), 5.6, "Rör 10-linjen"),
        (Point(x: 0, y: 27.9), 5.6, "0,1 mm från 10-linjen"),
        (Point(x: 52.81, y: 0), 5.6, "0,01 mm från 9-linjen"),
        (Point(x: 60, y: 0), 9.0, "5,2 mm från 9-linjen"),
        (Point(x: 0, y: 10), 5.6, "17,8 mm innanför 10-linjen"),
        (Point(x: 0, y: 260), 5.6, "7,2 mm från 1-linjen"),
    ])
    func scoreCheckReading(point: Point, caliber: Double, reading: String) {
        #expect(edgeMargins(point, caliber: caliber).reading == reading)
    }
}
