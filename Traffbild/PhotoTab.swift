import PhotosUI
import SwiftData
import SwiftUI
import TraffbildCore
import UIKit
import UniformTypeIdentifiers

/// Foto: a photo of the card (camera, Photos or Files), straightened, its holes found and
/// shown as thin gauge outlines to confirm, remove, add (tap) or move (drag, with a loupe);
/// then the scores. A scored photo is saved as a session of one series, dated when it was
/// taken, and kept in step with every change; one tap puts its holes on the board.
struct PhotoTab: View {
    var loadSample = false
    /// Puts holes on the board, on Skjut.
    var showOnBoard: (BoardDelivery) -> Void = { _ in }
    @Environment(\.modelContext) private var context
    @AppStorage(SettingKey.caliber) private var storedCaliber = Caliber.twentyTwo
    @State private var session = PhotoSession()
    @State private var pickerItem: PhotosPickerItem?
    @State private var showsCamera = false
    @State private var showsFiles = false
    @State private var selected: PhotoHole.ID?
    /// The series this photo is saved as, the only one of its session.
    @State private var saved: Series?
    /// Whether this photo is saved as a series: not the bundled sample, nor a photo whose
    /// series was taken away.
    @State private var keepsSeries = true
    @State private var isSample = false
    @State private var prepared = false

    var body: some View {
        NavigationStack {
            page
                .navigationTitle("Foto")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if session.phase != .reading {
                        ToolbarItem(placement: .topBarLeading) {
                            CaliberMenu(caliber: session.caliber, change: changeCaliber)
                                .accessibilityHint(session.phase == .scored ? "Läser fotot igen med en annan kaliber." : "")
                        }
                    }
                    if session.phase != .idle && session.phase != .reading {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Nytt foto", systemImage: "arrow.counterclockwise") {
                                selected = nil
                                saved = nil
                                session.reset()
                            }
                        }
                    }
                }
        }
        .onChange(of: pickerItem) {
            guard let item = pickerItem else { return }
            pickerItem = nil
            Task {
                // A photo that cannot be loaded (iCloud offline, unknown format) says so.
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    session.couldNotOpen()
                    return
                }
                read(data)
            }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image]) { result in
            // A file from another app is lent: read it while access is granted.
            guard case .success(let url) = result else { return }
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                session.couldNotOpen()
                return
            }
            read(data)
        }
        .onChange(of: session.holes) { keepSeries() }
        .onChange(of: session.caliber) { keepSeries() }
        .fullScreenCover(isPresented: $showsCamera) {
            CameraPicker { data in read(data) }
                .ignoresSafeArea()
        }
        .task {
            // Once: the calibre setting to start from, and the sample if asked for.
            guard !prepared else { return }
            prepared = true
            session.caliber = storedCaliber
            if loadSample { readSample() }
        }
    }

    /// One way in, the photo it read edge to edge, and once it is scored the actions on glass
    /// above the tab bar.
    private var page: some View {
        ScrollView {
            VStack(spacing: 16) {
                switch session.phase {
                case .idle:
                    PhotoStart(pickerItem: $pickerItem, takePhoto: { showsCamera = true }, chooseFile: { showsFiles = true }, trySample: readSample)
                        .padding(.horizontal, 16)
                case .reading:
                    ProgressView("Rätar upp kortet och letar hål …")
                        .frame(maxWidth: .infinity, minHeight: 300)
                case .needsTap:
                    if let photo = session.photo {
                        TapTheBlack(photo: photo) { point in Task { await session.useTap(at: point) } }
                            .padding(.horizontal, 16)
                    }
                case .scored:
                    PhotoResult(session: session, selected: $selected, savedOn: saved?.session?.date, isSample: isSample, removeSeries: removeSeries)
                case .failed(let message):
                    PhotoFailure(message: message, retry: session.reset)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.ground)
        .safeAreaBar(edge: .bottom) {
            if session.phase == .scored {
                PhotoBar(found: session.numbered.count, pending: session.hasPending, confirmAll: session.confirmAll, showOnBoard: deliver)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
    }

    /// Another calibre: a scored photo is read again with it.
    private func changeCaliber(_ caliber: Caliber) {
        selected = nil
        Task { await session.change(to: caliber) }
    }

    private func readSample() {
        guard let url = Bundle.main.url(forResource: "Exempeltavla", withExtension: "jpg"), let data = try? Data(contentsOf: url) else {
            session.couldNotOpen()
            return
        }
        session.caliber = .twentyTwo
        read(data, sample: true)
    }

    /// Reads a new photo; its series, if it gets one, is its own.
    private func read(_ data: Data, sample: Bool = false) {
        selected = nil
        saved = nil
        isSample = sample
        keepsSeries = !sample
        Task { await session.read(data) }
    }

    /// Saves the scored photo's holes as a session of one series dated when it was taken, or
    /// brings the saved series up to date; a session with no holes left goes.
    private func keepSeries() {
        guard keepsSeries, session.phase == .scored else { return }
        let shots = session.numbered.map(\.fit.shot)
        if let saved {
            guard !shots.isEmpty else {
                removeSaved()
                return
            }
            saved.replaceHoles(with: shots, origin: .photo)
            saved.session?.caliber = session.caliber.diameter
        } else if !shots.isEmpty {
            let photoSession = Session(date: session.date ?? .now, caliber: session.caliber.diameter)
            context.insert(photoSession)
            let series = photoSession.addSeries()
            for shot in shots { series.add(shot, origin: .photo) }
            saved = series
        }
        context.saveNow()
    }

    /// The photo's session taken away: this photo is not saved again.
    private func removeSeries() {
        removeSaved()
        keepsSeries = false
    }

    private func removeSaved() {
        if let photoSession = saved?.session { context.delete(photoSession) }
        saved = nil
        context.saveNow()
    }

    /// Confirms the holes and puts them on the board, with their sd, as the series they are saved as.
    private func deliver() {
        session.confirmAll()
        showOnBoard(BoardDelivery(shots: session.numbered.map(\.fit.shot), caliber: session.caliber, series: saved))
    }
}

/// Before a photo: what to photograph and one clear way in, Photos first, with the camera and
/// Files beside it and the sample to try it out.
private struct PhotoStart: View {
    @Binding var pickerItem: PhotosPickerItem?
    let takePhoto: () -> Void
    let chooseFile: () -> Void
    let trySample: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            TargetCanvas(half: 140)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 220)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Läs in din tavla")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Fotografera den rakt framifrån, med hela det svarta i bild. Hålen hittas och poängen räknas.")
                    .font(.callout)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 10) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Välj foto", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(PrimaryButtonStyle())
                HStack(spacing: 10) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button(action: takePhoto) {
                            Label("Ta foto", systemImage: "camera")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Button(action: chooseFile) {
                        Label("Från Filer", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            // The frame and shape inside the label: outside it, only the words take a tap.
            Button(action: trySample) {
                Text("Prova med exempelfoto")
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.top, 8)
    }
}

private struct PhotoFailure: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Palette.foreground)
            Button("Försök igen", action: retry)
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
        VStack(alignment: .leading, spacing: 10) {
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
/// picked hole and whether the photo is saved.
private struct PhotoResult: View {
    let session: PhotoSession
    @Binding var selected: PhotoHole.ID?
    /// The date of the session the photo is saved as.
    let savedOn: Date?
    let isSample: Bool
    let removeSeries: () -> Void

    var body: some View {
        let numbered = session.numbered
        if let card = session.card {
            PhotoCard(card: card, frameMM: session.frameMM, holes: numbered, caliber: session.caliber.diameter, selected: $selected,
                      add: { point in Task { await session.add(at: point) } },
                      move: { id, point in session.move(id, to: point) })
        }
        VStack(alignment: .leading, spacing: 12) {
            ScoreStrip(cells: numbered.map { hole in
                let score = hole.fit.shot.scored(caliber: session.caliber.diameter)
                return StripCell(value: score.value, innerTen: score.innerTen, checkWithGauge: score.checkWithGauge, pending: !hole.confirmed)
            })
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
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
            if let id = selected, let index = numbered.firstIndex(where: { $0.id == id }), let card = session.card {
                HoleInspector(hole: numbered[index], number: index + 1, card: card, frameMM: session.frameMM, caliber: session.caliber.diameter,
                              confirm: { session.confirm(id) },
                              remove: {
                                  session.remove(id)
                                  selected = nil
                              })
            }
            if let savedOn {
                HStack {
                    Label("Sparad som session \(savedOn.formatted(date: .abbreviated, time: .omitted))", systemImage: "checkmark.circle")
                        .foregroundStyle(Palette.good)
                    Spacer(minLength: 8)
                    Button("Ta bort sessionen", role: .destructive, action: removeSeries)
                        .frame(minHeight: 44)
                }
                .font(.footnote)
            } else if isSample {
                Text("Exempelfotot sparas inte.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 16)
    }

    /// "5 hål hittade · 2 att granska".
    private func found(_ holes: [PhotoHole]) -> String {
        guard !holes.isEmpty else { return "Inga hål hittade" }
        let pending = holes.filter { !$0.confirmed }.count
        return (holes.count == 1 ? "1 hål hittat" : "\(holes.count) hål hittade") + (pending > 0 ? " · \(pending) att granska" : "")
    }
}

/// The calibre the holes are scored with; on a photo, another one reads it again.
struct CaliberMenu: View {
    let caliber: Caliber
    let change: (Caliber) -> Void

    var body: some View {
        Menu {
            ForEach(Caliber.allCases) { option in
                Button(option.name) { change(option) }
            }
        } label: {
            // Text and symbol side by side: a Label in a toolbar shows its symbol alone.
            HStack(spacing: 4) {
                Text("Kaliber \(caliber.name)")
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
        // A toolbar keeps its text from growing past a point: held down, it shows large.
        .accessibilityShowsLargeContentViewer()
    }
}

/// Foto's actions on glass above the tab bar: confirm the holes found, and put them on the board.
private struct PhotoBar: View {
    let found: Int
    let pending: Bool
    let confirmAll: () -> Void
    let showOnBoard: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes one button under the other, each across the bar, so no
        // word breaks.
        let wide = typeSize.isAccessibilitySize
        let layout = wide ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        GlassEffectContainer(spacing: 8) {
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
                Button(action: showOnBoard) {
                    Label("Visa på tavlan", systemImage: "scope")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.onAccent)
                        .frame(maxWidth: wide ? .infinity : nil)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.accent)
                .disabled(found == 0)
            }
            .buttonStyle(.glass)
            .controlSize(.regular)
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

/// Markers on a photo: the gauge's outline at the fitted centre (white with a dark halo,
/// dashed in the accent when it is to be checked with the gauge, blue until confirmed) and a
/// small number.
enum PhotoMarks {
    static func draw(_ holes: [PhotoHole], in context: inout GraphicsContext, geometry: TargetGeometry, caliber: Double, selected: PhotoHole.ID?,
                     moving: PhotoHole.ID?, movingTo: Point?) {
        let radius = gauge(for: caliber) / 2 * geometry.scale
        for (index, hole) in holes.enumerated() {
            let at = hole.id == moving ? movingTo ?? hole.fit.fitted : hole.fit.fitted
            let c = geometry.point(at)
            let ring = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
            let flagged = hole.fit.shot.scored(caliber: caliber).checkWithGauge
            context.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 3)
            if flagged {
                context.stroke(ring, with: .color(Palette.accent), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            } else {
                context.stroke(ring, with: .color(hole.confirmed ? .white : Palette.data), lineWidth: 1.5)
            }
            if hole.id == selected {
                let outer = Path(ellipseIn: CGRect(x: c.x - radius - 5, y: c.y - radius - 5, width: 2 * radius + 10, height: 2 * radius + 10))
                context.stroke(outer, with: .color(Ink.region), lineWidth: 2)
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
    let remove: () -> Void

    var body: some View {
        let score = hole.fit.shot.scored(caliber: caliber)
        HStack(alignment: .top, spacing: 12) {
            Loupe(card: card, frameMM: frameMM, centre: hole.fit.fitted, caliber: caliber)
                .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 6) {
                Text("Hål \(number): \(score.value)")
                    .font(.headline)
                if score.checkWithGauge {
                    Label("Kontrollera med mall", systemImage: "flag.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.accentText)
                }
                Text("± \(hole.fit.sd.formatted(.number.precision(.fractionLength(1)))) mm")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                HStack(spacing: 8) {
                    if !hole.confirmed {
                        Button("Bekräfta", systemImage: "checkmark", action: confirm)
                    }
                    Button("Ta bort", systemImage: "trash", role: .destructive, action: remove)
                }
                .buttonStyle(SecondaryButtonStyle())
                .labelStyle(.titleAndIcon)
            }
        }
    }
}

/// The camera, for a photo of the card.
struct CameraPicker: UIViewControllerRepresentable {
    let onPhoto: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker

        init(_ parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.95) {
                parent.onPhoto(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

#Preview("Foto, start") {
    PhotoTab()
        .modelContainer(PreviewData.container)
}

#Preview("Foto, exempelfoto") {
    PhotoTab(loadSample: true)
        .modelContainer(PreviewData.container)
}

#Preview("Start") {
    PhotoStart(pickerItem: .constant(nil), takePhoto: {}, chooseFile: {}, trySample: {})
        .padding()
        .background(Palette.ground)
}

#Preview("Fel") {
    PhotoFailure(message: "Kunde inte läsa fotot. Ta ett nytt rakt framifrån, med hela det svarta i bild.", retry: {})
        .padding()
}

#Preview("Tryck i det svarta") {
    if let photo = PreviewPhoto.image {
        TapTheBlack(photo: photo) { _ in }
            .padding()
    }
}

#Preview("Kaliber och knappar") {
    VStack(alignment: .leading, spacing: 12) {
        CaliberMenu(caliber: .nineMillimetre) { _ in }
        PhotoBar(found: 5, pending: true, confirmAll: {}, showOnBoard: {})
        PhotoBar(found: 0, pending: false, confirmAll: {}, showOnBoard: {})
    }
    .padding()
    .background(Palette.ground)
}

#Preview("Kort, lupp och granskning") {
    @Previewable @State var selected: PhotoHole.ID?
    if let photo = PreviewPhoto.image {
        let hole = PhotoHole(HoleFit(x: 0, y: 0, sd: 0.4, fitted: .zero, correction: 0, method: .fit, score: 0.5), confirmed: false)
        ScrollView {
            VStack(spacing: 12) {
                PhotoCard(card: photo, frameMM: 280, holes: [hole], caliber: 5.6, selected: $selected, add: { _ in }, move: { _, _ in })
                Loupe(card: photo, frameMM: 280, centre: .zero, caliber: 5.6)
                    .frame(width: 128, height: 128)
                HoleInspector(hole: hole, number: 1, card: photo, frameMM: 280, caliber: 5.6, confirm: {}, remove: {})
            }
            .padding()
        }
    }
}

#Preview("Resultat") {
    PhotoResult(session: PhotoSession(), selected: .constant(nil), savedOn: nil, isSample: true, removeSeries: {})
}

/// The bundled sample photo, for previews.
private enum PreviewPhoto {
    static var image: CGImage? {
        Bundle.main.url(forResource: "Exempeltavla", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path)?.cgImage }
    }
}
