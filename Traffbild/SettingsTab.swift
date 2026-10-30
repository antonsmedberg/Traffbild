import SwiftUI
import TraffbildBoard
import TraffbildCore

/// Inställningar: what is set once for a range and seldom changed. The calibre, the card on
/// the board, the shots in a series, the training decimals, the score read aloud and the
/// sight's click value.
struct SettingsTab: View {
    @AppStorage(SettingKey.caliber) private var caliber = Caliber.twentyTwo
    @AppStorage(SettingKey.sheet) private var sheet = BoardSheet.gesab
    @AppStorage(SettingKey.shotsPerSeries) private var shotsPerSeries = Target.shotsPerSeries
    @AppStorage(SettingKey.trainingDecimals) private var decimals = false
    @AppStorage(SettingKey.speakScore) private var speakScore = false
    @AppStorage(SettingKey.clickMM) private var clickMM = 0.0

    var body: some View {
        NavigationStack {
            Form {
                // Notes as rows, not section footers: a footer's text stops growing at the
                // largest sizes.
                Section {
                    Group {
                        Picker("Kaliber", selection: $caliber) {
                            ForEach(Caliber.allCases) { Text($0.name).tag($0) }
                        }
                        Note("Grovkaliber mäts med 9,65 mm mall, .22 med 5,6 mm.")
                    }
                    .listRowBackground(Palette.surface)
                }
                Section {
                    Picker("Kort", selection: $sheet) {
                        ForEach(BoardSheet.allCases) { Text($0.name).tag($0) }
                    }
                    .listRowBackground(Palette.surface)
                } header: {
                    SectionHeading("Tavlan")
                }
                Section {
                    Group {
                        Picker("Skott per serie", selection: $shotsPerSeries) {
                            Text("5").tag(5)
                            Text("10").tag(10)
                        }
                        Toggle("Visa träningsdecimaler", isOn: $decimals)
                        Note("Ett träningsvärde med en decimal bredvid poängen, högst 10,9 och 0,0 för en miss. Det är inte ISSF-poäng.")
                        Toggle("Läs upp skotten", isOn: $speakScore)
                        Note("Varje nytt skott sägs högt, till exempel ”9, lågt till vänster”. Med VoiceOver på säger VoiceOver det i stället.")
                    }
                    .listRowBackground(Palette.surface)
                }
                Section {
                    Group {
                        Stepper(value: $clickMM, in: 0...20, step: 0.5) {
                            // The value under the name, so neither breaks mid-word at the largest sizes.
                            VStack(alignment: .leading, spacing: Space.half) {
                                Text("Klickvärde")
                                Text(clickMM > 0 ? "\(millimetres(clickMM)) per klick" : "Inte angivet")
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        Note("Hur långt ett klick på siktet flyttar träffarna på 25 m. Då säger sammanfattningen hur många klick du ska flytta.")
                    }
                    .listRowBackground(Palette.surface)
                }
                Section {
                    Group {
                        LabeledContent("Version", value: Self.version)
                        Note("Träffbild är ett träningsverktyg, inte certifierad poängräkning.")
                    }
                    .listRowBackground(Palette.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.ground)
            .navigationTitle("Inställningar")
        }
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }
}

/// A quiet line of explanation in a settings section.
private struct Note: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Palette.muted)
    }
}

#Preview("Inställningar") {
    SettingsTab()
}
