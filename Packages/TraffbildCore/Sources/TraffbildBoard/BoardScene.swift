// The 3D board: the card with its torn holes, the hardboard backer 3 mm behind it that
// shows through them, a sheet of marks just in front, the studio's image-based light and a
// raking light that casts shadows. The textures are drawn off the main actor and handed to
// RealityKit with `TextureResource.replace(using:options:)`.

import CoreGraphics
import Foundation
import Metal
import Observation
import RealityKit
import TraffbildCore

/// Draws the card's and the marks' textures off the main actor. What a texture set holds is
/// the scene's to know: the painter draws whatever it is asked for.
actor BoardPainter {
    /// Marks are drawn at 6 px/mm: their thinnest line, 0.6 mm, is still 3-4 pixels.
    static let marksPixelsPerMM = 6.0

    private let assets: BoardAssets
    private let palette: BoardPalette
    private var textures: CardTextures?
    private var marksContext: CGContext?
    /// How many times the card has been drawn: a test counts redraws with it.
    private(set) var cardDraws = 0

    init(assets: BoardAssets, palette: BoardPalette) {
        self.assets = assets
        self.palette = palette
    }

    /// The bare card and no marks, the card's roughness, and the hardboard in the range
    /// photos' colour, round the card and, darker, in its shade behind it.
    func start() throws -> (card: CardTextures.Images, marks: CGImage, roughness: CGImage, board: CGImage, shade: CGImage) {
        let textures = try card()
        return (try drawCard([]), try drawMarks(BoardMarks()), textures.roughness, try Self.shaded(assets.backerAlbedo, to: assets.backerColour),
                try Self.shaded(assets.backerAlbedo, to: assets.backerShade))
    }

    /// The hardboard texture at another mean colour, multiplied in linear light so its grain
    /// stays. Behind the card it is the card's shade, which image-based light can't cast.
    static func shaded(_ albedo: CGImage, to colour: CGColor) throws -> CGImage {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: 0, space: linear, bitmapInfo: info)
            else { throw BoardAssets.LoadError.unreadable("a linear bitmap") }
            return context
        }
        // The mean of the hardboard: shrunk to 16 x 16, then averaged.
        let small = try bitmap(16, 16)
        small.interpolationQuality = .high
        small.draw(albedo, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        guard let samples = small.data?.assumingMemoryBound(to: Float.self),
              let target = colour.converted(to: linear, intent: .defaultIntent, options: nil)?.components
        else { throw BoardAssets.LoadError.unreadable("the hardboard's colour") }
        let stride = small.bytesPerRow / 4
        var mean = [0.0, 0.0, 0.0]
        for row in 0..<16 {
            for column in 0..<16 {
                for channel in 0..<3 { mean[channel] += Double(samples[row * stride + column * 4 + channel]) / 256 }
            }
        }
        let factors = (0..<3).map { target[$0] / max(mean[$0], 1e-6) } + [1]
        let full = try bitmap(albedo.width, albedo.height)
        let rect = CGRect(x: 0, y: 0, width: albedo.width, height: albedo.height)
        full.draw(albedo, in: rect)
        full.setBlendMode(.multiply)
        guard let tint = CGColor(colorSpace: linear, components: factors) else { throw BoardAssets.LoadError.unreadable("the shade") }
        full.setFillColor(tint)
        full.fill(rect)
        // Floats only for the sums: back to 8-bit sRGB, a quarter of the memory.
        guard let out = CGContext(data: nil, width: albedo.width, height: albedo.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw BoardAssets.LoadError.unreadable("an sRGB bitmap") }
        out.draw(try CardTextures.image(full), in: rect)
        return try CardTextures.image(out)
    }

    /// The card's colour and normals with these holes.
    func drawCard(_ holes: [BoardHole]) throws -> CardTextures.Images {
        cardDraws += 1
        return try card().draw(holes)
    }

    /// The marks sheet with these marks.
    func drawMarks(_ marks: BoardMarks) throws -> CGImage {
        let context = try marksBitmap()
        context.clear(BoardPrint.cardRect)
        marks.draw(in: context, palette: palette)
        return try CardTextures.image(context)
    }

    private func card() throws -> CardTextures {
        if let textures { return textures }
        let made = try CardTextures(assets: assets)
        textures = made
        return made
    }

    private func marksBitmap() throws -> CGContext {
        if let marksContext { return marksContext }
        let made = try CardTextures.context(pixelsPerMM: Self.marksPixelsPerMM, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            alpha: .premultipliedLast)
        marksContext = made
        return made
    }
}

/// One of the board's two sets of changing textures: the card's colour and normals and the
/// marks, the materials that show them, and what they hold (nil: not known, so redraw).
@MainActor
final class TextureSet {
    let colour: TextureResource
    let normal: TextureResource
    let marks: TextureResource
    let paper: PhysicallyBasedMaterial
    let ink: UnlitMaterial
    var holes: [BoardHole]?
    var drawnMarks: BoardMarks?

    init(colour: TextureResource, normal: TextureResource, marks: TextureResource, roughness: TextureResource,
         holes: [BoardHole], drawnMarks: BoardMarks) {
        self.colour = colour
        self.normal = normal
        self.marks = marks
        var paper = PhysicallyBasedMaterial()
        paper.baseColor = .init(tint: .white, texture: .init(colour, sampler: BoardScene.sampler(repeating: false)))
        paper.normal = .init(texture: .init(normal, sampler: BoardScene.sampler(repeating: false)))
        paper.roughness = .init(scale: 1, texture: .init(roughness, sampler: BoardScene.sampler(repeating: false)))
        paper.metallic = 0.0
        // The openings are alpha 0: cut out, so the backer shows through.
        paper.opacityThreshold = 0.5
        self.paper = paper
        var ink = UnlitMaterial()
        ink.color = .init(tint: .white, texture: .init(marks, sampler: BoardScene.sampler(repeating: false)))
        ink.blending = .transparent(opacity: 1.0)
        self.ink = ink
        self.holes = holes
        self.drawnMarks = drawnMarks
    }
}

/// The board's RealityKit scene. Add `root` to a `RealityView` (or a `RealityRenderer`),
/// call `advance(by:)` every frame and `show(_:marks:)` whenever the holes or marks change.
///
/// The changing textures are double-buffered: a change fills the hidden set completely and
/// then both entities take its materials in one step, so no frame shows the opening in one
/// place and its normals or marks in another.
@MainActor
@Observable
public final class BoardScene {
    /// The light's strength and the studio's: tuned on renders of the card under both.
    static let rakeIntensity: Float = 5000
    static let studioExposure: Float = 0.3
    /// The hardboard round the card, metres: large enough to fill the view at any tilt.
    static let backerSide: Float = 1.2
    /// How fast the card eases toward where it is sent, per second.
    static let easing = 18.0
    /// The least time between two swaps: `replace(using:)` is not for frame-rate updates,
    /// so a drag shows its hole at most ten times a second.
    static let swapInterval = Duration.milliseconds(100)

    @ObservationIgnored public let root = Entity()
    /// The scene's camera: a `RealityView` uses it as it is; a renderer makes it active.
    @ObservationIgnored public let camera = Entity()
    /// Where the card is sent (by a gesture or a reset); it eases there frame by frame.
    @ObservationIgnored public var target = BoardPose.straight {
        didSet {
            target = target.clamped()
            if target.isStraight != isStraight { isStraight = target.isStraight }
        }
    }
    /// Where the card is drawn now: hits are measured against this.
    @ObservationIgnored public private(set) var pose = BoardPose.straight
    /// The view's size in points; the card is framed for its shape.
    @ObservationIgnored public var viewSize = CGSize(width: 1, height: 1)
    /// Whether the card is, or is on its way back to, straight and whole.
    public private(set) var isStraight = true
    /// Why the board could not be drawn, if it could not.
    public private(set) var failure: String?

    /// Replaces a texture's contents. Tests put in one that fails.
    @ObservationIgnored var upload: @MainActor (TextureResource, CGImage, TextureResource.CreateOptions) async throws -> Void = {
        try await $0.replace(using: $1, options: $2)
    }
    @ObservationIgnored let painter: BoardPainter
    @ObservationIgnored private let pivot = Entity()
    @ObservationIgnored private let cardEntity: ModelEntity
    @ObservationIgnored private let marksEntity: ModelEntity
    /// The set on show, and the one being filled.
    @ObservationIgnored private var front: TextureSet
    @ObservationIgnored private var back: TextureSet
    @ObservationIgnored private var lastSwap = ContinuousClock.now
    @ObservationIgnored private var wanted: (holes: [BoardHole], marks: BoardMarks)?
    @ObservationIgnored private var drawing = false
    @ObservationIgnored private var drawer: Task<Void, Never>?
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    private var aspect: Double { viewSize.height > 0 ? viewSize.width / viewSize.height : 1 }

    public init(assets: BoardAssets, palette: BoardPalette) async throws {
        painter = BoardPainter(assets: assets, palette: palette)
        let first = try await painter.start()
        let roughness = try await TextureResource(image: first.roughness, options: Self.options(.scalar))
        var sets: [TextureSet] = []
        for _ in 0..<2 {
            sets.append(TextureSet(colour: try await TextureResource(image: first.card.colour, options: Self.options(.color)),
                                   normal: try await TextureResource(image: first.card.normal, options: Self.options(.normal)),
                                   marks: try await TextureResource(image: first.marks, options: Self.options(.color)),
                                   roughness: roughness, holes: [], drawnMarks: BoardMarks()))
        }
        front = sets[0]
        back = sets[1]
        let studio = try await EnvironmentResource(equirectangular: assets.environment, options: .init(samplingQuality: .normal, compression: .none))
        let hardboard = (normal: try await TextureResource(image: assets.backerNormal, options: Self.options(.normal)),
                         roughness: try await TextureResource(image: assets.backerRoughness, options: Self.options(.scalar)))

        let cardMesh = MeshResource.generatePlane(width: Float(BoardPrint.cardWidth / 1000), height: Float(BoardPrint.cardHeight / 1000))
        cardEntity = ModelEntity(mesh: cardMesh, materials: [front.paper])
        marksEntity = ModelEntity(mesh: cardMesh, materials: [front.ink])
        marksEntity.position.z = 0.0004
        marksEntity.components.set(DynamicLightShadowComponent(castsShadow: false))

        var board = PhysicallyBasedMaterial()
        board.baseColor = .init(tint: .white, texture: .init(try await TextureResource(image: first.board, options: Self.options(.color)),
                                                             sampler: Self.sampler(repeating: true)))
        board.normal = .init(texture: .init(hardboard.normal, sampler: Self.sampler(repeating: true)))
        board.roughness = .init(scale: 1, texture: .init(hardboard.roughness, sampler: Self.sampler(repeating: true)))
        board.metallic = 0.0
        let tile = Float(assets.backerTile / 1000)
        board.textureCoordinateTransform = .init(scale: SIMD2(repeating: Self.backerSide / tile))
        let backer = ModelEntity(mesh: .generatePlane(width: Self.backerSide, height: Self.backerSide), materials: [board])
        backer.position.z = -0.003
        // Behind the card the hardboard is in its shade: what the holes show.
        var shaded = board
        shaded.baseColor = .init(tint: .white, texture: .init(try await TextureResource(image: first.shade, options: Self.options(.color)),
                                                               sampler: Self.sampler(repeating: true)))
        shaded.textureCoordinateTransform = .init(scale: SIMD2(Float(BoardPrint.cardWidth), Float(BoardPrint.cardHeight)) / 1000 / tile)
        let shade = ModelEntity(mesh: cardMesh, materials: [shaded])
        shade.position.z = -0.0029

        let light = Entity()
        light.components.set(ImageBasedLightComponent(source: .single(studio), intensityExponent: Self.studioExposure))
        for model in [cardEntity, backer, shade] {
            model.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
        }
        let rake = DirectionalLight()
        rake.light = DirectionalLightComponent(color: .white, intensity: Self.rakeIntensity)
        rake.shadow = DirectionalLightComponent.Shadow(shadowProjection: .automatic(maximumDistance: 1.5), depthBias: 1)
        // The light travels from the raking strip toward the card.
        rake.look(at: .zero, from: assets.rake, relativeTo: nil)

        camera.components.set(PerspectiveCameraComponent(near: 0.02, far: 10, fieldOfViewInDegrees: 30, fieldOfViewOrientation: .vertical))
        camera.position = [0, 0, Float(BoardPose.distance)]

        pivot.addChild(backer)
        pivot.addChild(shade)
        pivot.addChild(cardEntity)
        pivot.addChild(marksEntity)
        root.addChild(pivot)
        root.addChild(light)
        root.addChild(rake)
        root.addChild(camera)
        lastSwap = .now - Self.swapInterval
        place()
    }

    /// Moves the card on toward `target` and frames it: call once per frame.
    public func advance(by seconds: Double) {
        pose = pose.eased(toward: target, by: 1 - exp(-Self.easing * max(0, seconds)))
        place()
    }

    /// Puts the card at `target` at once.
    public func settle() {
        pose = target
        place()
    }

    /// Draws these holes and marks, off the main actor; a newer call replaces one not yet drawn.
    public func show(_ holes: [BoardHole], marks newMarks: BoardMarks) {
        wanted = (holes, newMarks)
        guard !drawing else { return }
        drawing = true
        drawer = Task { await drawWanted() }
    }

    /// Drops what is not yet drawn and stops drawing: for when the board goes away.
    public func stop() {
        wanted = nil
        drawer?.cancel()
    }

    /// Returns once everything asked of `show` is on the card.
    public func drawn() async {
        guard drawing else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Takes the latest wish, no sooner than `swapInterval` after the last swap, fills the
    /// hidden set with it and swaps; until no wish is left.
    private func drawWanted() async {
        while wanted != nil {
            let ready = lastSwap + Self.swapInterval
            if ContinuousClock.now < ready {
                do {
                    try await Task.sleep(until: ready, clock: .continuous)
                } catch {
                    break
                }
            }
            guard !Task.isCancelled, let next = wanted else { break }
            wanted = nil
            guard next.holes != front.holes || next.marks != front.drawnMarks else { continue }
            do {
                try await fill(back, with: next)
                swap()
            } catch {
                failure = String(describing: error)
            }
        }
        drawing = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// Brings a hidden set to these holes and marks, drawing only what it lacks. Its record
    /// is cleared first and set only once the upload has gone through, so it never claims
    /// what its textures do not hold.
    private func fill(_ set: TextureSet, with state: (holes: [BoardHole], marks: BoardMarks)) async throws {
        if set.holes != state.holes {
            set.holes = nil
            let card = try await painter.drawCard(state.holes)
            try await upload(set.colour, card.colour, Self.options(.color))
            try await upload(set.normal, card.normal, Self.options(.normal))
            set.holes = state.holes
        }
        if set.drawnMarks != state.marks {
            set.drawnMarks = nil
            let image = try await painter.drawMarks(state.marks)
            try await upload(set.marks, image, Self.options(.color))
            set.drawnMarks = state.marks
        }
    }

    /// Shows the filled set: both entities take its materials in one step.
    private func swap() {
        cardEntity.model?.materials = [back.paper]
        marksEntity.model?.materials = [back.ink]
        (front, back) = (back, front)
        lastSwap = .now
    }

    private func place() {
        let m = pose.transform
        pivot.transform = Transform(matrix: simd_float4x4(SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1),
                                                          SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3)))
        camera.components[PerspectiveCameraComponent.self]?.fieldOfViewInDegrees = Float(pose.fieldOfView(aspect: aspect) * 180 / .pi)
    }

    /// Uncompressed, so a texture replaced on every change is never re-encoded; mipmapped
    /// for the tilted, distant parts of the card.
    static func options(_ semantic: TextureResource.Semantic) -> TextureResource.CreateOptions {
        TextureResource.CreateOptions(semantic: semantic, compression: .none)
    }

    static func sampler(repeating: Bool) -> MaterialParameters.Texture.Sampler {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        descriptor.maxAnisotropy = 8
        descriptor.sAddressMode = repeating ? .repeat : .clampToEdge
        descriptor.tAddressMode = repeating ? .repeat : .clampToEdge
        return .init(descriptor)
    }
}
