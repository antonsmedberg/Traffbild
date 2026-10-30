import SwiftUI
import TraffbildCore

/// Skjut's controls in the tab bar's accessory, on its glass, with none of their own: Ångra,
/// Flagga, the series ("Serie 2"), which opens the series card, and "Starta serie" or "Avsluta
/// serie", the one prominent action, a solid capsule. As the system's own bars do, their text
/// grows with Dynamic Type only as far as the accessory's one height and the phone's width hold
/// it, and a long press shows each control large; the page above scales all the way. While shots
/// are followed, how that goes and how to stop take the accessory's place, floating on glass.
struct ShootControls: View {
    /// The text sizes the row tries, largest first: the largest that fits the width is used.
    static let typeCaps: [DynamicTypeSize] = [.xxxLarge, .xLarge, .large]

    let recorder: SessionRecorder
    let caliber: Double
    /// The hole being checked, flagged first; else the last one.
    let selected: Int?
    /// Where the series card's sheet grows from: the series button.
    var cardSource: Namespace.ID?
    /// Where previews and tests, which have no tab bar, lay the controls out as if in the accessory.
    var placement: TabViewBottomAccessoryPlacement?
    let undo: () -> Void
    let flag: (Int) -> Void
    let toggleSeries: () -> Void
    let openCard: () -> Void
    /// Set inside the tab bar's accessory: above the tab bar, or beside it when it is small.
    @Environment(\.tabViewBottomAccessoryPlacement) private var accessory

    private var card: BoardCard { recorder.card }

    var body: some View {
        let placement = placement ?? accessory
        if recorder.tracking.isActive, placement == nil {
            GlassEffectContainer(spacing: Space.one) {
                TrackingBar(tracking: recorder.tracking)
            }
            .controlSize(.large)
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(Self.typeCaps, id: \.self) { cap in
                    row(compact: placement == .inline)
                        .dynamicTypeSize(...cap)
                }
            }
        }
    }

    /// On the accessory's glass: no glass of their own, and the series button a solid capsule.
    /// Beside the small tab bar, only the series and its button.
    private func row(compact: Bool) -> some View {
        HStack(spacing: Space.half) {
            if !compact {
                undoButton
                flagButton
            }
            seriesPill
            Spacer(minLength: 0)
            seriesButton
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.one)
    }

    private var undoButton: some View {
        Button(action: undo) {
            Label("Ångra", systemImage: "arrow.uturn.backward")
                .labelStyle(.iconOnly)
                .modifier(HitArea())
        }
        .disabled(card.holes.isEmpty)
        .accessibilityShowsLargeContentViewer {
            Label("Ångra", systemImage: "arrow.uturn.backward")
        }
    }

    private var flagButton: some View {
        Button {
            if let target { flag(target) }
        } label: {
            Label(flagged ? "Ta bort flaggan" : "Flagga", systemImage: flagged ? "flag.slash" : "flag")
                .labelStyle(.iconOnly)
                .modifier(HitArea())
        }
        .disabled(target == nil)
        .accessibilityShowsLargeContentViewer {
            Label(flagged ? "Ta bort flaggan" : "Flagga", systemImage: flagged ? "flag.slash" : "flag")
        }
    }

    /// The series by its number; it opens the series card.
    private var seriesPill: some View {
        Button(action: openCard) {
            HStack(spacing: Space.one) {
                Text(title)
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.muted)
            }
            .font(.body.weight(.semibold))
            .modifier(HitArea())
        }
        .modifier(CardSource(namespace: cardSource))
        .accessibilityLabel("Serien")
        .accessibilityValue(title)
        .accessibilityHint("Visar seriens skott.")
        .accessibilityShowsLargeContentViewer {
            Label(title, systemImage: "list.bullet")
        }
    }

    private var seriesButton: some View {
        Button(seriesTitle, action: toggleSeries)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.onAccent)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Palette.accent)
            .accessibilityShowsLargeContentViewer {
                Label(seriesTitle, systemImage: recorder.seriesRunning ? "stop.fill" : "play.fill")
            }
    }

    private var seriesTitle: LocalizedStringKey { recorder.seriesRunning ? "Avsluta serie" : "Starta serie" }

    private var title: String { card.title }

    /// The hole Flagga flags: the one being checked, or the last one.
    private var target: Int? {
        if let selected, card.holes.indices.contains(selected) { return card.holes[selected].id }
        return card.holes.last?.id
    }

    private var flagged: Bool {
        card.holes.first { $0.id == target }?.flagged ?? false
    }
}

extension BoardCard {
    /// "Serie 2", or "Kortet" before the card is a series.
    var title: String { savedIn.map { "Serie \($0.series)" } ?? "Kortet" }
}

/// A hit area of at least 44 points square, for a button with no shape of its own.
private struct HitArea: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
    }
}

/// The series button as the place the series card's sheet grows from, where there is one.
private struct CardSource: ViewModifier {
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: SeriesCard.transition, in: namespace)
        } else {
            content
        }
    }
}

/// Skjut's controls, handed up from Skjut to the tab bar's accessory, which belongs to the tab
/// view.
@MainActor
@Observable
final class ShootBar {
    var controls: ShootControls?
}

/// The series card: its shots as rows, newest last, each swiped away to take it off, in a sheet
/// that grows out of the series button, on a solid surface, just as tall as its rows (or the
/// whole screen, for a long series or the largest text).
struct SeriesCard: View {
    /// The zoom from the series button to the sheet.
    static let transition = "series"

    let card: BoardCard
    let caliber: Double
    let title: String
    let remove: (Int) -> Void
    let close: () -> Void
    @AppStorage(SettingKey.trainingDecimals) private var decimals = false
    /// The rows' own height, measured off screen; zero until they are laid out.
    @State private var fitted = 0.0

    var body: some View {
        // The board stays in reach above the sheet while it is no taller than its rows.
        let rows: PresentationDetent = fitted > 0 ? .height(fitted) : .medium
        // From the sheet's top, however tall the sheet is.
        content
            .frame(maxHeight: .infinity, alignment: .top)
            .background {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { fitted = $0 }
            }
            .presentationDetents([rows, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: rows))
            // Text that opens out of glass sits on a solid sheet: through the sheet's own glass
            // the controls and the strip under it showed as blurred shapes behind the rows.
            .presentationBackground(Palette.surface)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.one) {
            HStack {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(title)
                        .font(.headline)
                    if let saved = card.savedIn {
                        Label("Sparas i sessionen \(saved.date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "sv_SE"))))",
                              systemImage: "checkmark.circle")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
                Spacer()
                // The whole 44-point square takes the tap, not just the symbol.
                Button(action: close) {
                    Label("Stäng", systemImage: "xmark")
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
                        .foregroundStyle(Palette.foreground)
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
                    Button("Följ med kameran", systemImage: "video", action: watch)
                }
                Button("Film från Bilder", systemImage: "film", action: chooseMovie)
                Button("Film från Filer", systemImage: "folder", action: chooseMovieFile)
            }
            .disabled(!canFollow)
            Section("Läs ett foto av tavlan") {
                if canTakePhoto {
                    Button("Ta foto", systemImage: "camera", action: takePhoto)
                }
                Button("Foto från Bilder", systemImage: "photo", action: choosePhoto)
                Button("Foto från Filer", systemImage: "folder", action: choosePhotoFile)
                Button("Prova med exempelfoto", systemImage: "photo.artframe", action: trySample)
            }
            if let demo {
                Section("Demo") {
                    Button(demo.running ? "Stoppa demoskott" : "Starta demoskott", systemImage: demo.running ? "stop" : "wand.and.stars",
                           action: demo.toggle)
                }
            }
        } label: {
            // A plain camera, with no frame round it, as toolbar symbols are.
            Label("Källa", systemImage: "camera")
        }
        .accessibilityLabel("Var skotten kommer från")
        .accessibilityInputLabels(["Källa", "Följ skotten", "Läs ett foto"])
    }
}

#Preview("Kontroller") {
    @Previewable @State var recorder = SessionRecorder(DemoData.laneNineteen)
    VStack(spacing: Space.three) {
        Spacer()
        ForEach([DynamicTypeSize.large, .accessibility5], id: \.self) { size in
            ShootControls(recorder: recorder, caliber: 5.6, selected: nil, placement: .expanded, undo: {}, flag: { _ in }, toggleSeries: {},
                          openCard: {})
                .padding(.vertical, Space.half)
                .glassEffect(.regular, in: .capsule)
                .dynamicTypeSize(size)
        }
    }
    .padding()
    .background(Palette.ground)
}

#Preview("Seriekortet") {
    @Previewable @State var card = BoardCard(DemoData.laneNineteen)
    @Previewable @State var opensSheet = true
    Palette.ground
        .sheet(isPresented: $opensSheet) {
            SeriesCard(card: card, caliber: 5.6, title: "Serie 2", remove: { _ in }, close: {})
        }
}

#Preview("Källa") {
    SourceMenu(canFollow: true, hasCamera: true, canTakePhoto: true, watch: {}, chooseMovie: {}, chooseMovieFile: {}, takePhoto: {},
               choosePhoto: {}, choosePhotoFile: {}, trySample: {}, demo: DemoSource(running: false) {})
        .padding()
}
