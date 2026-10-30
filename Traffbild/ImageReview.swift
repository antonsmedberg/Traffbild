import SwiftData
import SwiftUI
import TraffbildCore
import UIKit

/// A photo to review, as it came from the camera, Photos or Files; nil when it could not be
/// opened. The bundled sample is reviewed but never saved.
struct ReviewRequest: Identifiable {
    let id = UUID()
    let photo: Data?
    var isSample = false

    /// The photo bundled with the app, to try the review on.
    static var sample: ReviewRequest {
        ReviewRequest(photo: Bundle.main.url(forResource: "Exempeltavla", withExtension: "jpg").flatMap { try? Data(contentsOf: $0) }, isSample: true)
    }
}

/// Granska fotot: a photo of the card straightened, its holes found and shown as thin gauge
/// outlines to confirm, flag, remove, add (tap) or move (hold and drag, with a loupe), with
/// the printed rings to compare and how closely they were fitted. Then it is saved as a
/// session of one series dated when the photo was taken, each change kept beside what was
/// found, and its holes go on the board.
struct ImageReview: View {
    let request: ReviewRequest
    /// The holes for the board, at their calibre, and the series they are saved as (none for the sample).
    let done: (_ holes: [Shot], _ caliber: Caliber, _ series: Series?) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingKey.caliber) private var storedCaliber = Caliber.twentyTwo
    @State private var session = PhotoSession()
    @State private var selected: PhotoHole.ID?
    @State private var showsRings = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            page
                .navigationTitle("Granska fotot")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        // The standard close symbol, read as what it does here.
                        Button("Avbryt", systemImage: "xmark", role: .cancel) { dismiss() }
                    }
                }
                .alert("Kunde inte spara sessionen", isPresented: $saveFailed) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Fotot och hålen finns kvar här. Försök igen.")
                }
        }
        .task {
            session.caliber = storedCaliber
            if let photo = request.photo {
                await session.read(photo)
            } else {
                session.couldNotOpen()
            }
        }
    }

    /// The photo as it is read, edge to edge, and once it is scored the actions on glass at the bottom.
    private var page: some View {
        ScrollView {
            VStack(spacing: Space.two) {
                switch session.phase {
                case .idle, .reading:
                    ProgressView("Rätar upp kortet och letar hål …")
                        .frame(maxWidth: .infinity, minHeight: 300)
                case .needsTap:
                    if let photo = session.photo {
                        TapTheBlack(photo: photo) { point in Task { await session.useTap(at: point) } }
                            .padding(.horizontal, Space.two)
                    }
                case .scored:
                    PhotoResult(session: session, selected: $selected, showsRings: $showsRings, isSample: request.isSample)
                case .failed(let message):
                    PhotoFailure(message: message) { dismiss() }
                        .padding(.horizontal, Space.two)
                }
            }
            .padding(.bottom, Space.two)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.ground)
        .safeAreaBar(edge: .bottom) {
            if session.phase == .scored {
                ReviewBar(found: session.numbered.count, pending: session.hasPending, isSample: request.isSample,
                          confirmAll: session.confirmAll, finish: finish)
                    .padding(.horizontal, Space.two)
                    .padding(.bottom, Space.one)
            }
        }
    }

    /// Saves the photo as a session, unless it is the sample, and puts its holes on the board;
    /// a save that fails says so and leaves the review open.
    private func finish() {
        session.confirmAll()
        var series: Series?
        if !request.isSample {
            series = session.save(in: context, at: .now)
            guard series != nil else {
                saveFailed = true
                return
            }
        }
        done(session.numbered.map(\.fit.shot), session.caliber, series)
        dismiss()
    }
}

/// A photo that could not be read: what happened, and a way back to choose another.
private struct PhotoFailure: View {
    let message: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.two) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Palette.foreground)
            Button("Stäng", action: close)
                .buttonStyle(SecondaryButtonStyle())
        }
        .sheetStyle()
    }
}

/// When the black disk was not found: the photo, and a tap in the black to find it from.
private struct TapTheBlack: View {
    let photo: CGImage
    let onTap: (CGPoint) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.one) {
            Text("Hittade inte tavlan. Tryck mitt i det svarta.")
                .font(.callout)
            GeometryReader { proxy in
                let scale = min(proxy.size.width / Double(photo.width), proxy.size.height / Double(photo.height))
                Image(decorative: photo, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Double(photo.width) * scale, height: Double(photo.height) * scale)
                    .contentShape(Rectangle())
                    .onTapGesture { location in onTap(CGPoint(x: location.x / scale, y: location.y / scale)) }
                    .accessibilityLabel("Foto av tavlan")
                    .accessibilityAddTraits(.allowsDirectInteraction)
            }
            .aspectRatio(Double(photo.width) / Double(photo.height), contentMode: .fit)
        }
        .sheetStyle()
    }
}

/// The straightened card with its holes, edge to edge, then the strip, what was found, the
/// printed rings to compare, and the picked hole.
private struct PhotoResult: View {
    let session: PhotoSession
    @Binding var selected: PhotoHole.ID?
    @Binding var showsRings: Bool
    let isSample: Bool

    var body: some View {
        let numbered = session.numbered
        if let card = session.card {
            PhotoCard(card: card, frameMM: session.frameMM, holes: numbered, caliber: session.caliber.diameter, showsRings: showsRings,
                      selected: $selected,
                      add: { point in Task { await session.add(at: point) } },
                      move: { id, point in session.move(id, to: point) })
        }
        VStack(alignment: .leading, spacing: Space.two) {
            ScoreStrip(cells: numbered.map { hole in
                let score = hole.fit.shot.scored(caliber: session.caliber.diameter)
                return StripCell(value: score.value, innerTen: score.innerTen, checkWithGauge: score.checkWithGauge || hole.flagged,
                                 pending: !hole.confirmed)
            })
            VStack(alignment: .leading, spacing: Space.half) {
                HStack(spacing: Space.one) {
                    Text(found(numbered))
                        .font(.subheadline.weight(.semibold))
                    if session.fitting > 0 {
                        ProgressView().accessibilityLabel("Passar in hålet")
                    }
                }
                Text(numbered.isEmpty ? "Tryck där ett hål sitter för att lägga till det." : "Tryck på ett hål för att granska det, bredvid för att lägga till ett. Håll och dra för att flytta.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            Toggle(isOn: $showsRings) {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text("Visa ringarna")
                    if let error = session.ringError {
                        Text("Ringarna passar på ± \(millimetres(error)).")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .tint(Palette.accent)
            if let id = selected, let index = numbered.firstIndex(where: { $0.id == id }), let card = session.card {
                HoleInspector(hole: numbered[index], number: index + 1, card: card, frameMM: session.frameMM, caliber: session.caliber.diameter,
                              confirm: { session.confirm(id) },
                              flag: { session.toggleFlag(id) },
                              remove: {
                                  session.remove(id)
                                  selected = nil
                              })
            }
            if isSample {
                Text("Exempelfotot sparas inte.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, Space.two)
    }

    /// "5 hål hittade · 2 att granska".
    private func found(_ holes: [PhotoHole]) -> String {
        guard !holes.isEmpty else { return "Inga hål hittade" }
        let pending = holes.filter { !$0.confirmed }.count
        return (holes.count == 1 ? "1 hål hittat" : "\(holes.count) hål hittade") + (pending > 0 ? " · \(pending) att granska" : "")
    }
}

/// The review's actions on glass at the bottom: confirm the holes found, then save the session
/// and put its holes on the board (the sample's holes only go on the board).
private struct ReviewBar: View {
    let found: Int
    let pending: Bool
    let isSample: Bool
    let confirmAll: () -> Void
    let finish: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes one button under the other, each across the bar, so no
        // word breaks.
        let wide = typeSize.isAccessibilitySize
        let layout = wide ? AnyLayout(VStackLayout(spacing: Space.one)) : AnyLayout(HStackLayout(spacing: Space.one))
        GlassEffectContainer(spacing: Space.one) {
            layout {
                if pending {
                    Button(action: confirmAll) {
                        Text("Bekräfta alla")
                            .frame(maxWidth: wide ? .infinity : nil)
                    }
                }
                if !wide {
                    Spacer(minLength: 0)
                }
                Button(action: finish) {
                    Label(isSample ? "Lägg på tavlan" : "Spara session", systemImage: isSample ? "target" : "square.and.arrow.down")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.onAccent)
                        .frame(maxWidth: wide ? .infinity : nil)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.accent)
                .disabled(found == 0)
            }
            .buttonStyle(.glass)
            // The height of Skjut's controls.
            .controlSize(.large)
        }
    }
}

/// The straightened card and its holes: tap a hole to pick it, tap beside the holes to add
/// one, press and hold a hole, then drag it, to move it while a loupe shows it magnified.
/// (A plain drag scrolls the page.)
private struct PhotoCard: View {
    let card: CGImage
    let frameMM: Double
    let holes: [PhotoHole]
    let caliber: Double
    /// The scoring rings where the straightened card should have them, to compare with the print.
    var showsRings = false
    @Binding var selected: PhotoHole.ID?
    let add: (Point) -> Void
    let move: (PhotoHole.ID, Point) -> Void
    @State private var dragging: (id: PhotoHole.ID, point: Point, finger: CGPoint)?

    var body: some View {
        GeometryReader { proxy in
            let geometry = TargetGeometry(size: proxy.size, half: frameMM / 2)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    context.draw(Image(decorative: card, scale: 1).interpolation(.high), in: CGRect(origin: .zero, size: size))
                    if showsRings { RingsPainter.draw(in: &context, geometry: geometry) }
                    PhotoMarks.draw(holes, in: &context, geometry: geometry, caliber: caliber, selected: selected, moving: dragging?.id,
                                    movingTo: dragging?.point)
                }
                if let dragging {
                    Loupe(card: card, frameMM: frameMM, centre: dragging.point, caliber: caliber)
                        .frame(width: 128, height: 128)
                        .position(x: dragging.finger.x, y: max(70, dragging.finger.y - 110))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let point = geometry.millimetres(location)
                if let hit = nearest(to: point) {
                    selected = hit.id == selected ? nil : hit.id
                } else {
                    selected = nil
                    add(point)
                }
            }
            .gesture(LongPressGesture(minimumDuration: 0.3).sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    guard case .second(true, let drag?) = value else { return }
                    let start = geometry.millimetres(drag.startLocation)
                    guard let id = dragging?.id ?? nearest(to: start)?.id, let hole = holes.first(where: { $0.id == id }) else { return }
                    let moved = Point(x: hole.fit.fitted.x + drag.translation.width / geometry.scale,
                                      y: hole.fit.fitted.y - drag.translation.height / geometry.scale)
                    dragging = (id, moved, drag.location)
                    selected = id
                }
                .onEnded { _ in
                    if let dragging { move(dragging.id, dragging.point) }
                    dragging = nil
                })
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Uppriktat foto av tavlan")
        .accessibilityValue("\(holes.count) hål, \(holes.filter { !$0.confirmed }.count) att granska")
        .accessibilityHint("Tryck på ett hål för att granska det, tryck bredvid för att lägga till ett.")
        .accessibilityAddTraits(.allowsDirectInteraction)
    }

    private func nearest(to point: Point) -> PhotoHole? {
        holes.filter { hypot($0.fit.fitted.x - point.x, $0.fit.fitted.y - point.y) <= gauge(for: caliber) / 2 + 2 }
            .min { hypot($0.fit.fitted.x - point.x, $0.fit.fitted.y - point.y) < hypot($1.fit.fitted.x - point.x, $1.fit.fitted.y - point.y) }
    }
}

/// The scoring rings and the inner ten at their radii, thin and blue, over a straightened card.
enum RingsPainter {
    static func draw(in context: inout GraphicsContext, geometry: TargetGeometry) {
        let centre = geometry.point(.zero)
        for radius in (1...10).map(ringRadius) + [Target.innerTen] {
            let r = radius * geometry.scale
            let ring = Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r))
            context.stroke(ring, with: .color(Ink.region), lineWidth: 1)
        }
    }
}

/// Markers on a photo: the gauge's outline at the fitted centre, with a dark halo: blue until
/// confirmed, then white, dashed when it is to be checked with the gauge or flagged; a white
/// ring round the one picked; and a small number. Blue is only what the app found and the
/// shooter has not confirmed, and the rings it fitted.
enum PhotoMarks {
    static func draw(_ holes: [PhotoHole], in context: inout GraphicsContext, geometry: TargetGeometry, caliber: Double, selected: PhotoHole.ID?,
                     moving: PhotoHole.ID?, movingTo: Point?) {
        let radius = gauge(for: caliber) / 2 * geometry.scale
        for (index, hole) in holes.enumerated() {
            let at = hole.id == moving ? movingTo ?? hole.fit.fitted : hole.fit.fitted
            let c = geometry.point(at)
            let ring = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
            let flagged = hole.fit.shot.scored(caliber: caliber).checkWithGauge || hole.flagged
            context.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(ring, with: .color(hole.confirmed ? .white : Ink.region),
                           style: StrokeStyle(lineWidth: 1.5, dash: flagged ? [3, 2] : []))
            if hole.id == selected {
                let outer = Path(ellipseIn: CGRect(x: c.x - radius - 5, y: c.y - radius - 5, width: 2 * radius + 10, height: 2 * radius + 10))
                context.stroke(outer, with: .color(.black.opacity(0.6)), lineWidth: 4)
                context.stroke(outer, with: .color(.white), lineWidth: 2)
            }
            let text = context.resolve(Text(verbatim: "\(index + 1)").font(.caption2.weight(.bold)).foregroundStyle(.white))
            let size = text.measure(in: CGSize(width: 100, height: 100))
            let box = CGRect(x: c.x + radius * 0.75 + 2, y: c.y - radius * 0.75 - size.height - 2, width: size.width + 6, height: size.height + 2)
            context.fill(Path(roundedRect: box, cornerRadius: 3), with: .color(hole.confirmed ? Ink.holeEdge.opacity(0.85) : Ink.region.opacity(0.9)))
            context.draw(text, in: box.insetBy(dx: 3, dy: 1))
        }
    }
}

/// The photo round a point, magnified, with the gauge's outline and a fine cross.
struct Loupe: View {
    let card: CGImage
    let frameMM: Double
    let centre: Point
    let caliber: Double
    /// Millimetres across the loupe.
    var span = 16.0

    var body: some View {
        Canvas { context, size in
            let scale = size.width / span
            let side = frameMM * scale
            let origin = CGPoint(x: size.width / 2 - (centre.x + frameMM / 2) * scale, y: size.height / 2 - (frameMM / 2 - centre.y) * scale)
            context.draw(Image(decorative: card, scale: 1).interpolation(.high), in: CGRect(x: origin.x, y: origin.y, width: side, height: side))
            let r = gauge(for: caliber) / 2 * scale
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            let ring = Path(ellipseIn: CGRect(x: mid.x - r, y: mid.y - r, width: 2 * r, height: 2 * r))
            context.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 3)
            context.stroke(ring, with: .color(.white), lineWidth: 1.5)
            let cross = Path { path in
                path.move(to: CGPoint(x: mid.x - 6, y: mid.y))
                path.addLine(to: CGPoint(x: mid.x + 6, y: mid.y))
                path.move(to: CGPoint(x: mid.x, y: mid.y - 6))
                path.addLine(to: CGPoint(x: mid.x, y: mid.y + 6))
            }
            context.stroke(cross, with: .color(Palette.accent), lineWidth: 1)
        }
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
        .shadow(radius: 6)
        .accessibilityHidden(true)
    }
}

/// The picked hole, magnified like the loupe, with its value and what to do with it.
private struct HoleInspector: View {
    let hole: PhotoHole
    let number: Int
    let card: CGImage
    let frameMM: Double
    let caliber: Double
    let confirm: () -> Void
    let flag: () -> Void
    let remove: () -> Void

    var body: some View {
        let score = hole.fit.shot.scored(caliber: caliber)
        VStack(alignment: .leading, spacing: Space.two) {
            HStack(alignment: .top, spacing: Space.two) {
                Loupe(card: card, frameMM: frameMM, centre: hole.fit.fitted, caliber: caliber)
                    .frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: Space.one) {
                    Text("Hål \(number): \(score.value)")
                        .font(.headline)
                    if score.checkWithGauge || hole.flagged {
                        Label("Kontrollera med mall", systemImage: "flag.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Palette.foreground)
                    }
                    Text("± \(hole.fit.sd.formatted(.number.precision(.fractionLength(1)))) mm")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            }
            // One even row under the loupe while the words fit; at large text sizes one under
            // the other, each across the width.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.one) { actions }
                VStack(spacing: Space.one) { actions }
            }
            .buttonStyle(SecondaryButtonStyle())
            .labelStyle(.titleAndIcon)
        }
    }

    @ViewBuilder private var actions: some View {
        if !hole.confirmed {
            Button(action: confirm) {
                Label("Bekräfta", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
        }
        Button(action: flag) {
            Label(hole.flagged ? "Ta bort flaggan" : "Flagga", systemImage: hole.flagged ? "flag.slash" : "flag")
                .frame(maxWidth: .infinity)
        }
        Button(role: .destructive, action: remove) {
            Label("Ta bort", systemImage: "trash")
                .frame(maxWidth: .infinity)
        }
    }
}

#Preview("Granska exempelfotot") {
    ImageReview(request: .sample) { _, _, _ in }
        .modelContainer(PreviewData.container)
}

#Preview("Fel") {
    PhotoFailure(message: "Kunde inte läsa fotot. Ta ett nytt rakt framifrån, med hela det svarta i bild.") {}
        .padding()
}

#Preview("Tryck i det svarta") {
    if let photo = PreviewPhoto.image {
        TapTheBlack(photo: photo) { _ in }
            .padding()
    }
}

#Preview("Knappar") {
    VStack(alignment: .leading, spacing: Space.two) {
        ReviewBar(found: 5, pending: true, isSample: false, confirmAll: {}, finish: {})
        ReviewBar(found: 5, pending: false, isSample: true, confirmAll: {}, finish: {})
        ReviewBar(found: 0, pending: false, isSample: false, confirmAll: {}, finish: {})
    }
    .padding()
    .background(Palette.ground)
}

#Preview("Kort, ringar, lupp och granskning") {
    @Previewable @State var selected: PhotoHole.ID?
    if let photo = PreviewPhoto.image {
        let hole = PhotoHole(HoleFit(x: 0, y: 0, sd: 0.4, fitted: .zero, correction: 0, method: .fit, score: 0.5), confirmed: false)
        ScrollView {
            VStack(spacing: Space.two) {
                PhotoCard(card: photo, frameMM: 280, holes: [hole], caliber: 5.6, showsRings: true, selected: $selected, add: { _ in }, move: { _, _ in })
                Loupe(card: photo, frameMM: 280, centre: .zero, caliber: 5.6)
                    .frame(width: 128, height: 128)
                HoleInspector(hole: hole, number: 1, card: photo, frameMM: 280, caliber: 5.6, confirm: {}, flag: {}, remove: {})
            }
            .padding()
        }
    }
}

/// The bundled sample photo, for previews.
private enum PreviewPhoto {
    static var image: CGImage? {
        ReviewRequest.sample.photo.flatMap { UIImage(data: $0)?.cgImage }
    }
}
