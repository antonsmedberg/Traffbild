import PhotosUI
import SwiftData
import SwiftUI
import TraffbildCore
import UIKit
import UniformTypeIdentifiers

/// Foto: a photo of the card (camera, Photos or Files), straightened, its holes found and
/// shown as thin gauge outlines to confirm, remove, add (tap) or move (drag, with a loupe);
/// then the scores. A scored photo is saved as a series dated when it was taken, and kept in
/// step with every change; one tap puts its holes on the board.
struct PhotoTab: View {
    var loadSample = false
    /// Puts holes on the board, on Skjut.
    var showOnBoard: (BoardDelivery) -> Void = { _ in }
    @Environment(\.modelContext) private var context
    @Query(sort: \Profile.created) private var profiles: [Profile]
    @AppStorage(SettingKey.activeProfile) private var activeProfileID = ""
    @State private var session = PhotoSession()
    @State private var pickerItem: PhotosPickerItem?
    @State private var showsCamera = false
    @State private var showsFiles = false
    @State private var selected: PhotoHole.ID?
    /// The series this photo is saved as.
    @State private var saved: SavedSeries?
    /// Whether this photo is saved as a series: not the bundled sample, nor a photo whose
    /// series was taken away.
    @State private var keepsSeries = true
    @State private var isSample = false
    @State private var prepared = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    switch session.phase {
                    case .idle:
                        PhotoStart(caliber: $session.caliber, pickerItem: $pickerItem, takePhoto: { showsCamera = true }, chooseFile: { showsFiles = true },
                                   trySample: readSample)
                    case .reading:
                        ProgressView("Rätar upp kortet och letar hål …")
                            .frame(maxWidth: .infinity, minHeight: 300)
                    case .needsTap:
                        if let photo = session.photo {
                            TapTheBlack(photo: photo) { point in Task { await session.useTap(at: point) } }
                        }
                    case .scored:
                        PhotoResult(session: session, selected: $selected, savedOn: saved?.date, isSample: isSample,
                                    showOnBoard: deliver, removeSeries: removeSeries)
                    case .failed(let message):
                        PhotoFailure(message: message, retry: session.reset)
                    }
                }
                .padding(16)
            }
            .background(Palette.ground)
            .navigationTitle("Foto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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
            // Once: the active profile's calibre to start from, and the sample if asked for.
            guard !prepared else { return }
            prepared = true
            session.caliber = profiles.active(activeProfileID)?.caliber ?? .twentyTwo
            if loadSample { readSample() }
        }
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

    /// Saves the scored photo's holes as a series dated when it was taken, or brings the saved
    /// series up to date; a series with no holes left goes.
    private func keepSeries() {
        guard keepsSeries, session.phase == .scored else { return }
        let shots = session.numbered.map(\.fit.shot)
        if let saved {
            guard !shots.isEmpty else {
                context.delete(saved)
                self.saved = nil
                return
            }
            saved.shots = shots
            saved.caliber = session.caliber.diameter
        } else if !shots.isEmpty {
            let series = SavedSeries(date: session.date ?? .now, caliber: session.caliber.diameter, source: .photo, shots: shots)
            context.insert(series)
            saved = series
        }
    }

    /// The photo's series taken away: this photo is not saved again.
    private func removeSeries() {
        if let saved { context.delete(saved) }
        saved = nil
        keepsSeries = false
    }

    /// Confirms the holes and puts them on the board, with their sd, as the series they are saved as.
    private func deliver() {
        session.confirmAll()
        showOnBoard(BoardDelivery(shots: session.numbered.map(\.fit.shot), caliber: session.caliber, series: saved))
    }
}

private struct PhotoStart: View {
    @Binding var caliber: Caliber
    @Binding var pickerItem: PhotosPickerItem?
    let takePhoto: () -> Void
    let chooseFile: () -> Void
    let trySample: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.viewfinder")
                .font(.system(.largeTitle))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text("Fotografera tavlan rakt framifrån, med hela det svarta i bild.")
                .font(.callout)
                .multilineTextAlignment(.center)
            Picker("Kaliber", selection: $caliber) {
                ForEach(Caliber.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Ta foto", systemImage: "camera", action: takePhoto)
                    .buttonStyle(PrimaryButtonStyle())
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Välj foto", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                Button(action: chooseFile) {
                    Label("Välj fil", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            Button("Prova med exempelfoto", action: trySample)
                .buttonStyle(SecondaryButtonStyle())
        }
        .sheetStyle()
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

/// The straightened card with its holes, the strip and what to do next.
private struct PhotoResult: View {
    let session: PhotoSession
    @Binding var selected: PhotoHole.ID?
    /// The date of the series the photo is saved as.
    let savedOn: Date?
    let isSample: Bool
    let showOnBoard: () -> Void
    let removeSeries: () -> Void

    var body: some View {
        let numbered = session.numbered
        if let card = session.card {
            PhotoCard(card: card, frameMM: session.frameMM, holes: numbered, caliber: session.caliber.diameter, selected: $selected,
                      add: { point in Task { await session.add(at: point) } },
                      move: { id, point in session.move(id, to: point) })
        }
        VStack(alignment: .leading, spacing: 12) {
            CaliberMenu(caliber: session.caliber) { caliber in
                selected = nil
                Task { await session.change(to: caliber) }
            }
            .accessibilityHint("Läser fotot igen med en annan kaliber.")
            ScoreStrip(cells: numbered.map { hole in
                let score = hole.fit.shot.score(caliber: session.caliber.diameter)
                return StripCell(value: score.value, innerTen: score.innerTen, doubtful: score.doubtful, pending: !hole.confirmed)
            })
            if let id = selected, let index = numbered.firstIndex(where: { $0.id == id }), let card = session.card {
                HoleInspector(hole: numbered[index], number: index + 1, card: card, frameMM: session.frameMM, caliber: session.caliber.diameter,
                              confirm: { session.confirm(id) },
                              remove: {
                                  session.remove(id)
                                  selected = nil
                              })
            }
            PhotoActions(found: numbered.count, pending: session.hasPending, fitting: session.fitting > 0, savedOn: savedOn, isSample: isSample,
                         confirmAll: session.confirmAll, showOnBoard: showOnBoard, removeSeries: removeSeries)
        }
        .sheetStyle()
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
            Label("Kaliber \(caliber.name)", systemImage: "chevron.up.chevron.down")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
    }
}

private struct PhotoActions: View {
    let found: Int
    let pending: Bool
    let fitting: Bool
    let savedOn: Date?
    let isSample: Bool
    let confirmAll: () -> Void
    let showOnBoard: () -> Void
    let removeSeries: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(found == 0 ? "Inga hål hittade. Tryck där ett hål sitter." : "Tryck på ett hål för att granska det, håll och dra för att flytta det, tryck bredvid för att lägga till.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
            if fitting {
                ProgressView().accessibilityLabel("Passar in hålet")
            }
            Button("Visa på tavlan", systemImage: "scope", action: showOnBoard)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(found == 0)
            if pending {
                Button("Bekräfta alla", action: confirmAll)
                    .buttonStyle(SecondaryButtonStyle())
            }
            if let savedOn {
                HStack {
                    Label("Sparad som serie \(savedOn.formatted(date: .abbreviated, time: .omitted))", systemImage: "checkmark.circle")
                        .foregroundStyle(Palette.good)
                    Spacer(minLength: 8)
                    Button("Ta bort serien", role: .destructive, action: removeSeries)
                        .frame(minHeight: 44)
                }
                .font(.footnote)
            } else if isSample {
                Text("Exempelfotot sparas inte som serie.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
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
        .clipShape(RoundedRectangle(cornerRadius: 10))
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
/// amber dashed when the value is in doubt, blue until confirmed) and a small number.
enum PhotoMarks {
    static func draw(_ holes: [PhotoHole], in context: inout GraphicsContext, geometry: TargetGeometry, caliber: Double, selected: PhotoHole.ID?,
                     moving: PhotoHole.ID?, movingTo: Point?) {
        let radius = gauge(for: caliber) / 2 * geometry.scale
        for (index, hole) in holes.enumerated() {
            let at = hole.id == moving ? movingTo ?? hole.fit.fitted : hole.fit.fitted
            let c = geometry.point(at)
            let ring = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
            let doubtful = hole.fit.shot.score(caliber: caliber).doubtful
            context.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 3)
            if doubtful {
                context.stroke(ring, with: .color(Ink.doubt), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            } else {
                context.stroke(ring, with: .color(hole.confirmed ? .white : Palette.data), lineWidth: 1.5)
            }
            if hole.id == selected {
                let outer = Path(ellipseIn: CGRect(x: c.x - radius - 5, y: c.y - radius - 5, width: 2 * radius + 10, height: 2 * radius + 10))
                context.stroke(outer, with: .color(Ink.region), lineWidth: 2)
            }
            let text = context.resolve(Text(verbatim: "\(index + 1)").font(.caption2.weight(.bold)).foregroundStyle(doubtful ? Ink.doubt : .white))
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
            context.stroke(cross, with: .color(Palette.fire), lineWidth: 1)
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
        let score = hole.fit.shot.score(caliber: caliber)
        HStack(alignment: .top, spacing: 12) {
            Loupe(card: card, frameMM: frameMM, centre: hole.fit.fitted, caliber: caliber)
                .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 6) {
                Text("Hål \(number): \(score.value)\(score.doubtful ? "?" : "")")
                    .font(.headline)
                Text(score.doubtful ? "Osäker: \(alternativesText(score))" : "± \(hole.fit.sd.formatted(.number.precision(.fractionLength(1)))) mm")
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

    private func alternativesText(_ score: MeasuredScore) -> String {
        score.alternatives.map { "\($0) (\(Int((score.pmf[$0] * 100).rounded())) %)" }.joined(separator: " eller ")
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
    PhotoStart(caliber: .constant(.twentyTwo), pickerItem: .constant(nil), takePhoto: {}, chooseFile: {}, trySample: {})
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
        PhotoActions(found: 5, pending: true, fitting: true, savedOn: .now, isSample: false, confirmAll: {}, showOnBoard: {}, removeSeries: {})
    }
    .padding()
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
    PhotoResult(session: PhotoSession(), selected: .constant(nil), savedOn: nil, isSample: true, showOnBoard: {}, removeSeries: {})
        .padding()
}

/// The bundled sample photo, for previews.
private enum PreviewPhoto {
    static var image: CGImage? {
        Bundle.main.url(forResource: "Exempeltavla", withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path)?.cgImage }
    }
}
