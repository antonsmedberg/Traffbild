import SwiftUI
import TraffbildBoard
import TraffbildCore

/// Inställningar: what is set once for a range and seldom changed.
struct SettingsTab: View {
    @AppStorage(SettingKey.caliber) private var caliber = Caliber.twentyTwo
    @AppStorage(SettingKey.sheet) private var sheet = BoardSheet.gesab
    @AppStorage(SettingKey.speakScore) private var speakScore = false

    var body: some View {
        NavigationStack {
            Form {
                // Notes as rows, not section footers: a footer's text stops growing at the
                // largest sizes.
                Section {
                    Picker("Kaliber", selection: $caliber) {
                        ForEach(Caliber.allCases) { Text($0.name).tag($0) }
                    }
                    Note("Grovkaliber mäts med 9,65 mm mall, .22 med 5,6 mm.")
                }
                Section {
                    Picker("Kort", selection: $sheet) {
                        ForEach(BoardSheet.allCases) { Text($0.name).tag($0) }
                    }
                } header: {
                    // The system's header grey only nearly passes on this ground.
                    Text("Tavlan").foregroundStyle(Palette.muted)
                }
                Section {
                    Toggle("Läs upp skotten", isOn: $speakScore)
                    Note("Varje nytt skott sägs högt, till exempel ”9, lågt till vänster”. Med VoiceOver på säger VoiceOver det i stället.")
                }
                Section {
                    LabeledContent("Version", value: Self.version)
                    Note("Träffbild är ett träningsverktyg, inte certifierad poängräkning.")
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
