import SwiftUI
import TraffbildCore

/// Skjut's controls on glass at the bottom, four in one container: Ångra, Flagga, the score
/// pill, and "Starta serie" or "Avsluta serie", the one prominent button. The pill opens into
/// the series card, each shot a row to swipe away. While
/// shots are followed, how that goes and how to stop take their place.
struct ShootControls: View {
    let card: BoardCard
    let tracking: Tracking
    let caliber: Double
    let seriesRunning: Bool
    /// The series' number in the session; nil before it has one.
    let seriesNumber: Int?
    /// The hole being checked, flagged first; else the last one.
    let selected: Int?
    let undo: () -> Void
    let flag: (Int) -> Void
    let remove: (Int) -> Void
    let toggleSeries: () -> Void
    @State private var showsCard = false
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: Space.one) {
            if tracking.isActive {
                TrackingBar(tracking: tracking)
            } else {
                VStack(spacing: Space.one) {
                    if showsCard {
                        SeriesCard(card: card, caliber: caliber, title: title, remove: remove) {
                            withAnimation(.snappy) { showsCard = false }
                        }
                        .glassEffect(.regular, in: .rect(cornerRadius: Radius.card))
                        .glassEffectID("series", in: glass)
                    }
                    // One row while it fits; at large text sizes the series button goes under the rest.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.one) {
                            tools
                                .layoutPriority(1)
                            Spacer(minLength: 0)
                            seriesButton
                                .fixedSize()
                        }
                        VStack(alignment: .leading, spacing: Space.one) {
                            tools
                            seriesButton
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .controlSize(.regular)
                }
            }
        }
    }

    /// Ångra, Flagga and the pill.
    private var tools: some View {
        HStack(spacing: Space.one) {
            Button("Ångra", systemImage: "arrow.uturn.backward", action: undo)
                .disabled(card.holes.isEmpty)
            Button(flagged ? "Ta bort flaggan" : "Flagga", systemImage: flagged ? "flag.slash" : "flag") {
                if let target { flag(target) }
            }
            .disabled(target == nil)
            if !showsCard {
                pill
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
    }

    private var seriesButton: some View {
        Button(seriesRunning ? "Avsluta serie" : "Starta serie", action: toggleSeries)
            .font(.body.weight(.semibold))
            .foregroundStyle(Palette.onAccent)
            .buttonStyle(.glassProminent)
            .tint(Palette.accent)
    }

    /// The series in a word and a number; it opens into the series card.
    private var pill: some View {
        Button {
            withAnimation(.snappy) { showsCard = true }
        } label: {
            Text(pillText)
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .padding(.horizontal, Space.two)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID("series", in: glass)
        .accessibilityLabel("Serien")
        .accessibilityValue(pillText)
        .accessibilityHint("Visar seriens skott.")
    }

    private var title: String { seriesNumber.map { "Serie \($0)" } ?? "Kortet" }

    /// "Serie 2 · 37".
    private var pillText: String {
        let total = card.shots.reduce(0) { $0 + $1.scored(caliber: caliber).value }
        return card.holes.isEmpty ? title : "\(title) · \(total)"
    }

    /// The hole Flagga flags: the one being checked, or the last one.
    private var target: Int? {
        if let selected, card.holes.indices.contains(selected) { return card.holes[selected].id }
        return card.holes.last?.id
    }

    private var flagged: Bool {
        card.holes.first { $0.id == target }?.flagged ?? false
    }
}

/// The series card: its shots as rows, newest last, each swiped away to take it off, on a
/// solid sheet inside the glass.
private struct SeriesCard: View {
    let card: BoardCard
    let caliber: Double
    let title: String
    let remove: (Int) -> Void
    let close: () -> Void
    @AppStorage(SettingKey.trainingDecimals) private var decimals = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.one) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                // The whole 44-point square takes the tap, not just the chevron.
                Button(action: close) {
                    Label("Stäng", systemImage: "chevron.down")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
            }
            if card.holes.isEmpty {
                Text("Inga skott än. Tryck där ett hål sitter.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
            }
            // The rows as they are while they fit; at the largest sizes, or with ten shots, they
            // scroll inside the card rather than squeeze into each other.
            ViewThatFits(in: .vertical) {
                rows
                ScrollView {
                    rows
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(Space.two)
        // A solid sheet in the glass: over the scoreboard and the strip the rows must read at
        // both ends of the glass slider and with Reduce Transparency. The glass round it keeps
        // the pill's morph into the card.
        .background(Palette.surface, in: .rect(cornerRadius: Radius.card - Space.one))
        .padding(Space.one)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(card.holes.enumerated()), id: \.element.id) { index, hole in
                let cell = cell(hole)
                ShotRow(number: index + 1, cell: cell, clock: clockReading(clockAngle(hole.shot.point)),
                        spoken: shotSentence(hole.shot, caliber: caliber, number: index + 1, flagged: hole.flagged)
                            + (cell.decimal.map { ", träning \(tenths($0))" } ?? ""))
                    .swipeActions {
                        Button("Ta bort", systemImage: "trash", role: .destructive) { remove(hole.id) }
                    }
            }
        }
        .swipeActionsContainer()
    }

    private func cell(_ hole: CardShot) -> StripCell {
        let score = hole.shot.scored(caliber: caliber)
        return StripCell(value: score.value, innerTen: score.innerTen, checkWithGauge: score.checkWithGauge || hole.flagged,
                         decimal: decimals ? score.decimal : nil)
    }
}

/// One shot in the series card: its number, its value with an x for an inner ten and a flag
/// to check, and where it sits as a clock; to VoiceOver, the shot as a sentence.
private struct ShotRow: View {
    let number: Int
    let cell: StripCell
    let clock: String
    let spoken: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the accessibility sizes the clock goes under the value, which then keeps the width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: Space.two))
        layout {
            HStack(spacing: Space.two) {
                Text("\(number)")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .frame(minWidth: 24, alignment: .leading)
                Text("\(cell.value)")
                    .font(.display(.title3))
                    .monospacedDigit()
                if cell.innerTen {
                    Text(verbatim: "x")
                        .font(.display(.footnote))
                        .foregroundStyle(Palette.accentText)
                }
                if cell.checkWithGauge {
                    Image(systemName: "flag.fill")
                        .font(.footnote)
                        .foregroundStyle(Palette.accentText)
                }
                if let decimal = cell.decimal {
                    Text("träning \(tenths(decimal))")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Palette.muted)
                }
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text("kl \(clock)")
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// Demo shots in Källa, debug builds only: whether they are coming in, and what starts or
/// stops them.
struct DemoSource {
    var running: Bool
    var toggle: () -> Void
}

/// Where the shots come from: followed through the camera or a recording, or read from a
/// photo of the card; in debug builds, demo shots too. A toolbar item, read by its full name.
struct SourceMenu: View {
    let canFollow: Bool
    let hasCamera: Bool
    let canTakePhoto: Bool
    let watch: () -> Void
    let chooseMovie: () -> Void
    let chooseMovieFile: () -> Void
    let takePhoto: () -> Void
    let choosePhoto: () -> Void
    let choosePhotoFile: () -> Void
    let trySample: () -> Void
    var demo: DemoSource?

    var body: some View {
        Menu {
            Section("Följ skotten") {
                if hasCamera {
                    Button("Följ med kameran", systemImage: "camera", action: watch)
                }
                Button("Film från Bilder", systemImage: "photo.on.rectangle", action: chooseMovie)
                Button("Film från Filer", systemImage: "folder", action: chooseMovieFile)
            }
            .disabled(!canFollow)
            Section("Läs ett foto av tavlan") {
                if canTakePhoto {
                    Button("Ta foto", systemImage: "camera.viewfinder", action: takePhoto)
                }
                Button("Foto från Bilder", systemImage: "photo", action: choosePhoto)
                Button("Foto från Filer", systemImage: "doc.viewfinder", action: choosePhotoFile)
                Button("Prova med exempelfoto", systemImage: "photo.artframe", action: trySample)
            }
            if let demo {
                Section("Demo") {
                    Button(demo.running ? "Stoppa demoskott" : "Starta demoskott", systemImage: demo.running ? "stop" : "wand.and.stars",
                           action: demo.toggle)
                }
            }
        } label: {
            Label("Källa", systemImage: "plus.viewfinder")
        }
        .accessibilityLabel("Var skotten kommer från")
        .accessibilityInputLabels(["Källa", "Följ skotten", "Läs ett foto"])
    }
}

#Preview("Kontroller") {
    @Previewable @State var card = BoardCard(DemoData.laneNineteen)
    @Previewable @State var tracking = Tracking()
    VStack {
        Spacer()
        ShootControls(card: card, tracking: tracking, caliber: 5.6, seriesRunning: true, seriesNumber: 2, selected: nil,
                      undo: {}, flag: { _ in }, remove: { _ in }, toggleSeries: {})
            .padding()
    }
    .background(Palette.ground)
}

#Preview("Seriekortet") {
    @Previewable @State var card = BoardCard(DemoData.laneNineteen)
    SeriesCard(card: card, caliber: 5.6, title: "Serie 2", remove: { _ in }, close: {})
        .glassEffect(.regular, in: .rect(cornerRadius: Radius.card))
        .padding()
        .background(Palette.ground)
}

#Preview("Källa") {
    SourceMenu(canFollow: true, hasCamera: true, canTakePhoto: true, watch: {}, chooseMovie: {}, chooseMovieFile: {}, takePhoto: {},
               choosePhoto: {}, choosePhotoFile: {}, trySample: {}, demo: DemoSource(running: false) {})
        .padding()
}
