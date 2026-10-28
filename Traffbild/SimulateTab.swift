import Charts
import SwiftData
import SwiftUI
import TraffbildCore

/// Simulera: a gun and shooter profile at 25 or 50 m, its exact odds per series, and what
/// would gain the most points.
struct SimulateTab: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Profile.created) private var profiles: [Profile]
    @AppStorage(SettingKey.activeProfile) private var activeProfileID = ""
    @AppStorage(SettingKey.distance) private var distance = 25
    @State private var editing: Profile?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let profile = profiles.active(activeProfileID) {
                        ProfileSheet(profiles: profiles, activeID: $activeProfileID, distance: $distance, edit: { editing = profile }, add: addProfile)
                        let shooter = profile.shooter
                        OddsSheet(distribution: scoreDistribution(shooter.model(distance: Double(distance)), caliber: shooter.caliber.diameter))
                        GainsSheet(gains: pointGains(shooter, distance: Double(distance)))
                    } else {
                        ContentUnavailableView {
                            Label("Ingen profil", systemImage: "person.crop.circle.badge.plus")
                        } actions: {
                            Button("Lägg till profil", action: addProfile)
                                .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
                .padding(16)
            }
            .background(Palette.ground)
            .navigationTitle("Simulera")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editing) { profile in
                ProfileEditor(profile: profile, delete: {
                    context.delete(profile)
                    editing = nil
                })
                .presentationDetents([.large])
            }
        }
    }

    private func addProfile() {
        let profile = Profile(name: "Ny profil", caliber: .twentyTwo, groupSize: 25, holdSigma: 25)
        context.insert(profile)
        activeProfileID = profile.id.uuidString
        editing = profile
    }
}

private struct ProfileSheet: View {
    let profiles: [Profile]
    @Binding var activeID: String
    @Binding var distance: Int
    let edit: () -> Void
    let add: () -> Void

    var body: some View {
        let profile = profiles.active(activeID)
        VStack(alignment: .leading, spacing: 12) {
            SheetHeading(title: "Vapen och skytt")
            HStack {
                Picker("Profil", selection: $activeID) {
                    ForEach(profiles) { Text($0.name).tag($0.id.uuidString) }
                }
                .labelsHidden()
                Spacer()
                IconButton(title: "Ändra profilen", symbol: "slider.horizontal.3", action: edit)
                IconButton(title: "Ny profil", symbol: "plus", action: add)
            }
            if let shooter = profile?.shooter {
                Text("\(shooter.caliber.name) · pistolens grupp \(Int(shooter.groupSize)) mm · din spridning \(Int(shooter.holdSigma)) mm")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            Picker("Avstånd", selection: $distance) {
                Text("25 m").tag(25)
                Text("50 m").tag(50)
            }
            .pickerStyle(.segmented)
        }
        .sheetStyle()
    }
}

/// The exact score distribution of a series: no simulation, the same numbers every time.
private struct OddsSheet: View {
    let distribution: ScoreDistribution

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetHeading(title: "Per serie, räknat exakt")
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Figure(value: distribution.mean.formatted(.number.precision(.fractionLength(1))), label: "snitt")
                Figure(value: "\(distribution.p10)–\(distribution.p90)", label: "8 av 10 serier")
                Figure(value: "\(Int((distribution.atLeast(45) * 100).rounded())) %", label: "45 eller mer")
            }
            let low = max(0, distribution.p10 - 8)
            Chart(Array(distribution.total.enumerated().filter { $0.offset >= low }), id: \.offset) { total, p in
                BarMark(x: .value("Summa", total), y: .value("Sannolikhet", p))
                    .foregroundStyle(Palette.data)
            }
            .chartXScale(domain: low...50)
            .chartXAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(Palette.line)
                    AxisValueLabel().foregroundStyle(Palette.muted)
                }
            }
            .chartYAxis(.hidden)
            .frame(height: 130)
            .accessibilityLabel("Sannolikhet för varje seriesumma")
            .accessibilityValue("Oftast \(distribution.median)")
            Text("Inre tior per serie: \(distribution.innerTensPerSeries.formatted(.number.precision(.fractionLength(1))))")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        }
        .sheetStyle()
    }
}

/// A number with a small label under it.
struct Figure: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(.display(.title))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(Palette.muted)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What each change is worth, largest first.
private struct GainsSheet: View {
    let gains: [PointGain]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetHeading(title: "Vad ger mest poäng?")
            ForEach(gains, id: \.change) { gain in
                HStack {
                    Text(title(gain.change))
                    Spacer()
                    Text("\(gain.points >= 0.05 ? "+" : "")\(gain.points.formatted(.number.precision(.fractionLength(1))))")
                        .font(.display(.title3))
                        .monospacedDigit()
                        .foregroundStyle(gain.points >= 0.05 ? Palette.good : Palette.muted)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Poäng per serie jämfört med nu.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        }
        .sheetStyle()
    }

    private func title(_ change: PointGain.Change) -> LocalizedStringKey {
        switch change {
        case .steadierHold: "Stadigare hållning (−20 %)"
        case .tighterGun: "Bättre vapen (−20 % grupp)"
        case .centred: "Träffbilden centrerad"
        case .noFlyers: "Inga flygare"
        }
    }
}

/// A profile's gun and shooter, with sliders.
private struct ProfileEditor: View {
    @Bindable var profile: Profile
    let delete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Namn") {
                    TextField("Namn", text: $profile.name)
                }
                Section {
                    Picker("Kaliber", selection: $profile.caliber) {
                        ForEach(Caliber.allCases) { Text($0.name).tag($0) }
                    }
                    SliderRow(label: "Grupp, 5 skott från stöd", value: $profile.groupSize, range: 5...80, unit: "mm")
                    Text("Pistolens egen spridning: \(profile.shooter.gunSigma.formatted(.number.precision(.fractionLength(0)))) mm.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                } header: {
                    Text("Vapen")
                }
                Section {
                    SliderRow(label: "Din spridning", value: $profile.holdSigma, range: 4...60, unit: "mm")
                    SliderRow(label: "Höjd mot bredd", value: $profile.aspect, range: 0.6...1.8, unit: "×", digits: 2)
                    SliderRow(label: "Förskjutning åt höger", value: $profile.offsetX, range: -60...60, unit: "mm")
                    SliderRow(label: "Förskjutning uppåt", value: $profile.offsetY, range: -60...60, unit: "mm")
                    SliderRow(label: "Flygare", value: $profile.flyerRate, range: 0...0.2, unit: "%", scale: 100)
                } header: {
                    Text("Skytt")
                } footer: {
                    Text("Allt gäller på 25 m; på 50 m växer spridning och förskjutning med avståndet.")
                }
                Section {
                    Button("Ta bort profilen", role: .destructive, action: delete)
                }
            }
            .navigationTitle(profile.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klar") { dismiss() }
                }
            }
        }
    }
}

private struct SliderRow: View {
    let label: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    var digits = 0
    var scale = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text("\((value * scale).formatted(.number.precision(.fractionLength(digits)))) \(unit)")
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
            }
            Slider(value: $value, in: range) {
                Text(label)
            }
        }
    }
}

#Preview("Simulera") {
    SimulateTab()
        .modelContainer(PreviewData.container)
}

#Preview("Profil") {
    ProfileSheet(profiles: Profile.starters(), activeID: .constant(""), distance: .constant(25), edit: {}, add: {})
        .padding()
}

#Preview("Odds och vinster") {
    let profile = ShooterProfile(name: "Min .22", caliber: .twentyTwo, groupSize: 20, holdSigma: 26)
    ScrollView {
        VStack(spacing: 12) {
            OddsSheet(distribution: scoreDistribution(profile.model(), caliber: 5.6))
            GainsSheet(gains: pointGains(profile))
            Figure(value: "45,9", label: "snitt")
        }
        .padding()
    }
    .background(Palette.ground)
}

#Preview("Ändra profil") {
    ProfileEditor(profile: Profile.starters()[0], delete: {})
        .modelContainer(PreviewData.container)
}

#Preview("Reglage") {
    SliderRow(label: "Din spridning", value: .constant(26), range: 4...60, unit: "mm")
        .padding()
}
