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

/// Draws the card's and the marks' textures off the main actor. It remembers what it drew
/// last and redraws only what changed.
actor BoardPainter {
    struct Frame: Sendable {
        var card: CardTextures.Images?
        var marks: CGImage?
    }

    /// Marks are drawn at 6 px/mm: their thinnest line, 0.6 mm, is still 3-4 pixels.
    static let marksPixelsPerMM = 6.0

    private let assets: BoardAssets
    private let palette: BoardPalette
    private var textures: CardTextures?
    private var marksContext: CGContext?
    private var lastHoles: [BoardHole]?
    private var lastMarks: BoardMarks?

    init(assets: BoardAssets, palette: BoardPalette) {
        self.assets = assets
        self.palette = palette
    }

    /// The bare card, its roughness and no marks: the first frame; and the hardboard in the
    /// range photos' colour, round the card and, darker, in its shade behind it.
    func start() throws -> (frame: Frame, roughness: CGImage, board: CGImage, shade: CGImage) {
        let textures = try card()
        let frame = try draw([], BoardMarks())
        return (frame, textures.roughness, try Self.shaded(assets.backerAlbedo, to: assets.backerColour),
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

    /// What changed since the last call, drawn; nil for what is unchanged.
    func draw(_ holes: [BoardHole], _ marks: BoardMarks) throws -> Frame {
        var frame = Frame()
        if holes != lastHoles {
            frame.card = try card().draw(holes)
            lastHoles = holes
        }
        if marks != lastMarks {
            let context = try marksBitmap()
            context.clear(BoardPrint.cardRect)
            marks.draw(in: context, palette: palette)
            frame.marks = try CardTextures.image(context)
            lastMarks = marks
        }
        return frame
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

/// The board's RealityKit scene. Add `root` to a `RealityView` (or a `RealityRenderer`),
/// call `advance(by:)` every frame and `show(_:marks:)` whenever the holes or marks change.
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

    @ObservationIgnored private let pivot = Entity()
    @ObservationIgnored private let painter: BoardPainter
    @ObservationIgnored private let colour: TextureResource
    @ObservationIgnored private let normal: TextureResource
    @ObservationIgnored private let marks: TextureResource
    @ObservationIgnored private var wanted: (holes: [BoardHole], marks: BoardMarks)?
    @ObservationIgnored private var drawing = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    private var aspect: Double { viewSize.height > 0 ? viewSize.width / viewSize.height : 1 }

    public init(assets: BoardAssets, palette: BoardPalette) async throws {
        painter = BoardPainter(assets: assets, palette: palette)
        let first = try await painter.start()
        guard let card = first.frame.card, let bareMarks = first.frame.marks else { throw BoardAssets.LoadError.unreadable("the bare card") }
        colour = try await TextureResource(image: card.colour, options: Self.options(.color))
        normal = try await TextureResource(image: card.normal, options: Self.options(.normal))
        marks = try await TextureResource(image: bareMarks, options: Self.options(.color))
        let roughness = try await TextureResource(image: first.roughness, options: Self.options(.scalar))
        let studio = try await EnvironmentResource(equirectangular: assets.environment, options: .init(samplingQuality: .normal, compression: .none))
        let hardboard = (normal: try await TextureResource(image: assets.backerNormal, options: Self.options(.normal)),
                         roughness: try await TextureResource(image: assets.backerRoughness, options: Self.options(.scalar)))

        let cardMesh = MeshResource.generatePlane(width: Float(BoardPrint.cardWidth / 1000), height: Float(BoardPrint.cardHeight / 1000))
        var paper = PhysicallyBasedMaterial()
        paper.baseColor = .init(tint: .white, texture: .init(colour, sampler: Self.sampler(repeating: false)))
        paper.normal = .init(texture: .init(normal, sampler: Self.sampler(repeating: false)))
        paper.roughness = .init(scale: 1, texture: .init(roughness, sampler: Self.sampler(repeating: false)))
        paper.metallic = 0.0
        // The openings are alpha 0: cut out, so the backer shows through.
        paper.opacityThreshold = 0.5
        let cardEntity = ModelEntity(mesh: cardMesh, materials: [paper])

        var ink = UnlitMaterial()
        ink.color = .init(tint: .white, texture: .init(marks, sampler: Self.sampler(repeating: false)))
        ink.blending = .transparent(opacity: 1.0)
        let marksEntity = ModelEntity(mesh: cardMesh, materials: [ink])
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
        Task { await drawWanted() }
    }

    /// Returns once everything asked of `show` is on the card.
    public func drawn() async {
        guard drawing else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func drawWanted() async {
        while let next = wanted {
            wanted = nil
            do {
                let frame = try await painter.draw(next.holes, next.marks)
                if let card = frame.card {
                    try await colour.replace(using: card.colour, options: Self.options(.color))
                    try await normal.replace(using: card.normal, options: Self.options(.normal))
                }
                if let image = frame.marks {
                    try await marks.replace(using: image, options: Self.options(.color))
                }
            } catch {
                failure = String(describing: error)
            }
        }
        drawing = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    private func place() {
        let m = pose.transform
        pivot.transform = Transform(matrix: simd_float4x4(SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1),
                                                          SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3)))
        camera.components[PerspectiveCameraComponent.self]?.fieldOfViewInDegrees = Float(pose.fieldOfView(aspect: aspect) * 180 / .pi)
    }

    /// Uncompressed, so a texture replaced on every change is never re-encoded; mipmapped
    /// for the tilted, distant parts of the card.
    private static func options(_ semantic: TextureResource.Semantic) -> TextureResource.CreateOptions {
        TextureResource.CreateOptions(semantic: semantic, compression: .none)
    }

    private static func sampler(repeating: Bool) -> MaterialParameters.Texture.Sampler {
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
