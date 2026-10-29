import Charts
import SwiftData
import SwiftUI
import TraffbildCore

/// What the saved series say: each test as one plain word, the numbers in a drawer, the
/// heat map from 10 shots, the series totals and, once there is data, the forecast.
struct AnalysisTab: View {
    enum Scope: Hashable {
        case latest
        case all
    }

    @Query(sort: \SavedSeries.date) private var saved: [SavedSeries]
    @State private var scope = Scope.all
    @State private var centreFire = false
    @State private var showsDetails = false
    @State private var heat: HeatOverlay?

    private var hasBothClasses: Bool { Set(saved.map(\.isCentreFire)).count == 2 }
    private var inClass: [SavedSeries] {
        let wanted = hasBothClasses ? centreFire : saved.first?.isCentreFire ?? false
        return saved.filter { $0.isCentreFire == wanted }
    }
    private var chosen: [SavedSeries] { scope == .latest ? Array(inClass.suffix(1)) : inClass }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if saved.isEmpty {
                        ContentUnavailableView("Inga sparade serier", systemImage: "chart.dots.scatter",
                                               description: Text("Spara en serie under Skjut eller Foto, så läser den här sidan den."))
                    } else {
                        AnalysisPickers(scope: $scope, centreFire: $centreFire, showsClass: hasBothClasses)
                        let reading = GroupReading(chosen.map(\.shots), caliber: chosen.last?.caliber ?? 5.6)
                        TargetCanvas(holes: reading.marks, group: reading.groupMarks, heat: heat, half: 115)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Tavla med \(reading.points.count) skott")
                            .accessibilityValue(heat == nil ? "Ingen värmekarta under 10 skott" : "Med värmekarta")
                        VerdictSheet(reading: reading, showDetails: { showsDetails = true })
                            .sheet(isPresented: $showsDetails) {
                                DetailsDrawer(reading: reading)
                                    .presentationDetents([.medium, .large])
                            }
                        SeriesTotals(series: inClass)
                        ProgressSheet(series: inClass)
                    }
                }
                .padding(16)
            }
            .background(Palette.ground)
            .navigationTitle("Sessioner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !saved.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ShareLink("Som CSV", item: SeriesExport(series: saved, format: .csv), preview: SharePreview("traffbild.csv"))
                            ShareLink("Som JSON", item: SeriesExport(series: saved, format: .json), preview: SharePreview("traffbild.json"))
                        } label: {
                            Label("Exportera", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .task(id: chosen.flatMap(\.points)) {
                heat = HeatOverlay(shots: chosen.flatMap(\.points))
            }
        }
    }
}

/// One series or several, read with the tests that fit them.
struct GroupReading {
    let series: [[Point]]
    let caliber: Double
    /// The holes with their measured sd, so the ones to check with the gauge are flagged as on
    /// the strip.
    let holes: [Shot]
    let points: [Point]
    let stats: GroupStats
    /// The spread round each series' own centre: moving the sight between series is not spread.
    let model: FittedModel?
    /// On series centres when several series are pooled, else on the shots.
    let centre: CentreTest
    /// Flyers only make sense within one series.
    let flyers: [Flyer]
    let flyerP: Double?
    /// Shots scoring 8 or lower, and whether they lean one way: only when the centre was
    /// tested and is not off, since an offset centre also pulls the low shots one way.
    let lowShots: [Point]
    let lean: Rayleigh?

    init(_ series: [[Shot]], caliber: Double) {
        self.series = series.map { $0.map(\.point) }
        self.caliber = caliber
        holes = series.flatMap { $0 }
        points = holes.map(\.point)
        stats = groupStats(points, caliber: caliber)
        model = fitModel(self.series)
        centre = series.count > 1 ? pooledCentreTest(self.series) : centreTest(points)
        flyers = series.count == 1 ? flyerTest(points) : []
        flyerP = series.count == 1 ? TraffbildCore.flyerP(points) : nil
        lowShots = points.filter { scoreShot($0, caliber: caliber).value <= 8 }
        lean = centre.kind == .tooFew || centre.significant || lowShots.count < 5 ? nil : rayleighTest(lowShots)
    }

    /// Numbered only for one series; more holes than that would bury the target in numbers.
    var marks: [HoleMark] {
        holes.marks(caliber: caliber, numbered: series.count == 1)
    }

    var spread: SpreadInterval? { model?.sigmaInterval ?? stats.sigmaInterval }

    /// Half the shots of a round normal group lie within sqrt(2 ln 2) sigma of its centre.
    var halfWithin: Double? { spread.map { (2 * log(2.0)).squareRoot() * $0.sigma } }

    var flaggedCount: Int { holes.filter { $0.scored(caliber: caliber).checkWithGauge }.count }

    /// Why the low shots get no verdict.
    var leanMissing: LocalizedStringKey {
        if centre.kind == .tooFew { return series.count > 1 ? "Behöver 3 serier" : "Behöver 3 skott" }
        return centre.significant ? "Mitten är förskjuten" : "Behöver 5 skott på 8 eller lägre"
    }

    var groupMarks: GroupMarks? {
        guard points.count >= 2, let mpi = stats.mpi else { return nil }
        return GroupMarks(centre: mpi, test: centre.kind == .tooFew ? nil : centre)
    }

    /// The poster's causes for where the centre sits, when it sits off beyond chance.
    var causes: (sector: Int, causes: [Cause])? {
        guard centre.significant, let angle = stats.direction else { return nil }
        return causesAt(angle)
    }
}

private struct AnalysisPickers: View {
    @Binding var scope: AnalysisTab.Scope
    @Binding var centreFire: Bool
    let showsClass: Bool

    var body: some View {
        VStack(spacing: 8) {
            Picker("Vilka serier", selection: $scope) {
                Text("Alla serier").tag(AnalysisTab.Scope.all)
                Text("Senaste").tag(AnalysisTab.Scope.latest)
            }
            if showsClass {
                Picker("Kaliber", selection: $centreFire) {
                    Text(".22").tag(false)
                    Text("Grovkaliber").tag(true)
                }
            }
        }
        .pickerStyle(.segmented)
    }
}

/// Each test as one word: Säker, Trolig or Inget säkert.
private struct VerdictSheet: View {
    let reading: GroupReading
    let showDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetHeading(title: "Vad gruppen säger")
            VerdictRow(title: "Mitten förskjuten", p: reading.centre.p,
                       detail: reading.centre.significant ? reading.stats.direction.map { "mot kl \(clockReading($0))" } : nil,
                       missing: reading.series.count > 1 ? "Behöver 3 serier" : "Behöver 3 skott")
            if reading.series.count == 1 {
                VerdictRow(title: "Flygare", p: reading.flyerP,
                           detail: reading.flyers.first.map { "skott \($0.index + 1)" }, missing: "Behöver 5 skott")
            }
            VerdictRow(title: "Låga skott åt ett håll", p: reading.lean?.p,
                       detail: reading.lean.flatMap { $0.p < 0.05 ? $0.direction.map { "mot kl \(clockReading($0))" } : nil },
                       missing: reading.leanMissing)
            if let found = reading.causes {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tavlans sektor kl \(sectors[found.sector].clock)")
                        .font(.subheadline.weight(.semibold))
                    ForEach(found.causes.prefix(3), id: \.self) { cause in
                        Text(cause.sv)
                            .font(.subheadline)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) { Rectangle().fill(Palette.accent).frame(width: 3) }
                    }
                }
            }
            Button("Detaljer", systemImage: "chevron.up", action: showDetails)
                .buttonStyle(SecondaryButtonStyle())
        }
        .sheetStyle()
    }
}

private struct VerdictRow: View {
    let title: LocalizedStringKey
    let p: Double?
    let detail: String?
    let missing: LocalizedStringKey

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 4)
            if let p {
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                }
                VerdictPill(verdict: Verdict(p: p))
            } else {
                Text(missing)
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The numbers behind the words.
private struct DetailsDrawer: View {
    let reading: GroupReading
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Gruppen") {
                    DetailRow(label: "Skott", value: "\(reading.points.count)")
                    DetailRow(label: "Kontrollera med mall", value: "\(reading.flaggedCount)")
                    if let sigma = reading.spread {
                        DetailRow(label: "Spridning", value: "\(mm(sigma.sigma)) (95 %: \(mm(sigma.low, digits: 0))–\(mm(sigma.high, digits: 0)))")
                    }
                    if let offset = reading.stats.offset, let direction = reading.stats.direction {
                        DetailRow(label: "Mitten", value: "\(mm(offset)) mot kl \(clockReading(direction))")
                    }
                    if let spread = reading.stats.extremeSpread {
                        DetailRow(label: "Största avstånd", value: mm(spread))
                    }
                    if let half = reading.halfWithin {
                        DetailRow(label: "Halva skotten inom", value: mm(half))
                    }
                }
                Section("Prövningar") {
                    DetailRow(label: reading.series.count > 1 ? "Mitten, på seriernas mitt" : "Mitten", value: pText(reading.centre.p))
                    if let largest = largestOffset(reading.centre), !reading.centre.significant {
                        DetailRow(label: "Kan inte utesluta förskjutning upp till", value: mm(largest, digits: 0))
                    }
                    if reading.series.count == 1 {
                        DetailRow(label: "Flygare (× antal skott)", value: pText(reading.flyerP))
                    }
                    DetailRow(label: "Låga skott (\(reading.lowShots.count))", value: pText(reading.lean?.p))
                }
                if reading.centre.significant, let mpi = reading.stats.mpi {
                    let sight = sightCorrection(mpi)
                    Section("Om siktet") {
                        DetailRow(label: "Flytta träffarna", value: "\(mm(sight.horizontal.mm, digits: 0)) \(word(sight.horizontal.direction)), \(mm(sight.vertical.mm, digits: 0)) \(word(sight.vertical.direction))")
                        Text("Bakre siktet flyttas åt samma håll som träffarna ska. Ligger nästa serie likadant kan det vara siktet.")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
                Section {
                    Text("Säker: p under 0,01. Trolig: under 0,05. Annars inget säkert. Blå fylld: där gruppens verkliga mitt ligger med 95 % säkerhet. Blå streckad: där 95 % av nästa skott hamnar.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            }
            .navigationTitle("Detaljer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klar") { dismiss() }
                }
            }
        }
    }

    private func mm(_ value: Double, digits: Int = 1) -> String {
        "\(value.formatted(.number.precision(.fractionLength(digits)))) mm"
    }

    private func pText(_ p: Double?) -> String {
        guard let p else { return "–" }
        return p < 0.001 ? "p < 0,001" : "p = \(p.formatted(.number.precision(.fractionLength(p < 0.01 ? 3 : 2))))"
    }

    private func word(_ direction: SightCorrection.Direction) -> String {
        switch direction {
        case .right: "åt höger"
        case .left: "åt vänster"
        case .up: "uppåt"
        case .down: "nedåt"
        }
    }
}

private struct DetailRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        LabeledContent(label) {
            Text(value).monospacedDigit()
        }
    }
}

/// Totals of the full five-shot series, oldest first. The bars stand on the chart's floor,
/// not on 0: Charts draws a mark past its domain, out of the card.
struct SeriesTotals: View {
    let series: [SavedSeries]

    var body: some View {
        let full = series.filter { $0.shots.count == Target.shotsPerSeries }
        VStack(alignment: .leading, spacing: 10) {
            SheetHeading(title: "Seriesummor")
            if full.isEmpty {
                Text("Hela serier om fem skott visas här.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            } else {
                let low = max(0, (full.map(\.total).min() ?? 0) - 5)
                Chart(Array(full.enumerated()), id: \.offset) { index, entry in
                    BarMark(x: .value("Serie", index + 1), yStart: .value("Golv", low), yEnd: .value("Summa", entry.total))
                        .foregroundStyle(Palette.data)
                        .annotation(position: .top) {
                            Text("\(entry.total)").font(.caption2).foregroundStyle(Palette.foreground)
                        }
                }
                .chartYScale(domain: low...50)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 150)
                .accessibilityLabel("Seriesummor")
                .accessibilityValue(full.map { "\($0.total)" }.joined(separator: ", "))
            }
        }
        .sheetStyle()
    }
}

/// The trend of the spread over time, carried up to 12 weeks ahead with its 80 % band,
/// never further ahead than the series reach back.
private struct ProgressSheet: View {
    let series: [SavedSeries]

    var body: some View {
        let caliber = series.last?.caliber ?? 5.6
        VStack(alignment: .leading, spacing: 10) {
            SheetHeading(title: "Prognos")
            switch progressForecast(series.map { DatedSeries(date: $0.date, shots: $0.points) }, caliber: caliber) {
            case .needsMore(let more, let days, let weeks):
                Text(needsText(more: more, days: days, weeks: weeks))
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            case .trend(let trend):
                ForecastChart(trend: trend)
                ForEach(trend.steps, id: \.weeksAhead) { step in
                    HStack {
                        Text("Om \(Int(step.weeksAhead)) veckor")
                        Spacer()
                        Text("\(points(step.points)) (\(points(step.pointsLow))–\(points(step.pointsHigh)))")
                            .font(.display(.body))
                            .monospacedDigit()
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
                Text("Poäng per serie för en centrerad grupp. En trend, inget löfte: bandet visar hur mycket den kan slå fel.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .sheetStyle()
    }

    private func points(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    private func needsText(more: Int, days: Int, weeks: Int) -> String {
        var parts: [String] = []
        if more > 0 { parts.append(more == 1 ? "1 serie till" : "\(more) serier till") }
        if days > 0 { parts.append(days == 1 ? "skott en dag till" : "skott \(days) dagar till") }
        if weeks > 0 { parts.append("serier över minst två veckor (\(weeks == 1 ? "en vecka" : "\(weeks) veckor") till)") }
        return "Prognosen behöver \(parts.joined(separator: " och ")), med minst tre skott i varje serie."
    }
}

private struct ForecastChart: View {
    let trend: ProgressTrend

    var body: some View {
        Chart {
            ForEach(trend.observations, id: \.self) { observation in
                PointMark(x: .value("Veckor", observation.weeks), y: .value("Spridning", observation.sigma))
                    .foregroundStyle(Palette.data)
            }
            ForEach(trend.steps, id: \.weeksAhead) { step in
                AreaMark(x: .value("Veckor", step.weeks), yStart: .value("Lägst", step.sigmaLow), yEnd: .value("Högst", step.sigmaHigh))
                    .foregroundStyle(Palette.data.opacity(0.18))
                LineMark(x: .value("Veckor", step.weeks), y: .value("Trend", step.sigma))
                    .foregroundStyle(Palette.accent)
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(Palette.line)
                AxisValueLabel().foregroundStyle(Palette.muted)
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(Palette.line)
                AxisValueLabel().foregroundStyle(Palette.muted)
            }
        }
        .chartXAxisLabel { Text("Veckor").foregroundStyle(Palette.muted) }
        .chartYAxisLabel { Text("Spridning, mm").foregroundStyle(Palette.muted) }
        .frame(height: 140)
        .accessibilityLabel("Spridning över tid med prognos")
        .accessibilityValue("Spridningen ändras \(Int((trend.weeklyChange * 100).rounded())) procent per vecka")
    }
}

/// Every saved series (SPEC "Data"): JSON with every series, its shots and their sd, or
/// CSV with one row per shot, for the share sheet.
struct SeriesExport: Transferable {
    enum Format {
        case csv
        case json
    }

    let series: [ExportedSeries]
    let format: Format

    init(series: [SavedSeries], format: Format) {
        self.series = series.map { ExportedSeries(title: $0.title, date: $0.date, caliber: $0.caliber, shots: $0.shots) }
        self.format = format
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in Data(exportCSV(export.series).utf8) }
            .suggestedFileName("traffbild.csv")
            .exportingCondition { $0.format == .csv }
        // An encoding error reaches the share sheet, which says the export failed.
        DataRepresentation(exportedContentType: .json) { export in try exportJSON(export.series) }
            .suggestedFileName("traffbild.json")
            .exportingCondition { $0.format == .json }
    }
}

#Preview("Analys") {
    AnalysisTab()
        .modelContainer(PreviewData.container)
}

#Preview("Val") {
    AnalysisPickers(scope: .constant(.all), centreFire: .constant(false), showsClass: true)
        .padding()
}

#Preview("Besked och detaljer") {
    let reading = GroupReading([DemoData.laneNineteen], caliber: 5.6)
    ScrollView {
        VStack(spacing: 12) {
            VerdictSheet(reading: reading, showDetails: {})
            VerdictRow(title: "Mitten förskjuten", p: 0.004, detail: "mot kl 9", missing: "Behöver 3 skott")
            DetailRow(label: "Skott", value: "5")
        }
        .padding()
    }
    .background(Palette.ground)
}

#Preview("Detaljlåda") {
    DetailsDrawer(reading: GroupReading(DemoData.series().map(\.shots), caliber: 5.6))
}

#Preview("Summor och prognos") {
    let series = DemoData.series()
    ScrollView {
        VStack(spacing: 12) {
            SeriesTotals(series: series)
            ProgressSheet(series: series)
            if case .trend(let trend) = progressForecast(series.map { DatedSeries(date: $0.date, shots: $0.points) }, caliber: 5.6) {
                ForecastChart(trend: trend)
            }
        }
        .padding()
    }
    .background(Palette.ground)
}
