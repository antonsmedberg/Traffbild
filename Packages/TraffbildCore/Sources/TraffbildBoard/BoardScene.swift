// The 3D board: the card with its torn holes, the hardboard backer 3 mm behind it that
// shows through them, a thin ring round the hole being checked, the studio's image-based
// light and a raking light that casts shadows. The card's textures are drawn in tiles off
// the main actor and handed to RealityKit with `TextureResource.replace(using:options:)`.

import CoreGraphics
import Foundation
import Metal
import Observation
import RealityKit
import TraffbildCore

/// Draws the card's tiles off the main actor. What a tile shows is the scene's to know: the
/// painter draws whatever it is asked for.
actor BoardPainter {
    private let assets: BoardAssets
    private var textures: CardTextures?
    /// How many tiles have been drawn: a test counts redraws with it.
    private(set) var tileDraws = 0

    init(assets: BoardAssets) {
        self.assets = assets
    }

    /// The hardboard in the range photos' colour, round the card and, darker, in its shade
    /// behind it.
    func backer() throws -> (board: CGImage, shade: CGImage) {
        (try Self.shaded(assets.backerAlbedo, to: assets.backerColour), try Self.shaded(assets.backerAlbedo, to: assets.backerShade))
    }

    /// The colour and normals of the card over `region` (a tile), with these holes.
    func drawTile(_ region: CGRect, holes: [BoardHole]) throws -> CardTextures.Images {
        tileDraws += 1
        return try card().draw(holes, over: region, colourPixelsPerMM: TileGrid.colourPixelsPerMM, normalPixelsPerMM: TileGrid.normalPixelsPerMM)
    }

    /// The card's roughness over `region` (a tile), which no hole changes.
    func roughness(_ region: CGRect) throws -> CGImage {
        try card().roughness(over: region, pixelsPerMM: TileGrid.roughnessPixelsPerMM)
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

    private func card() throws -> CardTextures {
        if let textures { return textures }
        let made = try CardTextures(assets: assets)
        textures = made
        return made
    }
}

/// A tile's changing textures: its colour (alpha 0 in the openings) and its normals.
struct TileTextures {
    let colour: TextureResource
    let normal: TextureResource
}

/// A tile of the card on show: its entity, its roughness, which never changes, and the
/// textures it shows with the holes they hold.
@MainActor
final class CardTile {
    let region: CGRect
    let entity: ModelEntity
    private let roughness: TextureResource
    private(set) var textures: TileTextures
    private(set) var holes: [BoardHole] = []

    init(region: CGRect, mesh: MeshResource, textures: TileTextures, roughness: TextureResource) {
        self.region = region
        self.roughness = roughness
        self.textures = textures
        entity = ModelEntity(mesh: mesh, materials: [])
        entity.model?.materials = [paper(textures)]
    }

    /// Shows `new`, which holds `holes`.
    func show(_ new: TileTextures, holding holes: [BoardHole]) {
        textures = new
        self.holes = holes
        entity.model?.materials = [paper(new)]
    }

    private func paper(_ textures: TileTextures) -> PhysicallyBasedMaterial {
        var paper = PhysicallyBasedMaterial()
        paper.baseColor = .init(tint: .white, texture: .init(textures.colour, sampler: BoardScene.sampler(repeating: false)))
        paper.normal = .init(texture: .init(textures.normal, sampler: BoardScene.sampler(repeating: false)))
        paper.roughness = .init(scale: 1, texture: .init(roughness, sampler: BoardScene.sampler(repeating: false)))
        paper.metallic = 0.0
        // The openings are alpha 0: cut out, so the backer shows through.
        paper.opacityThreshold = 0.5
        return paper
    }
}

/// The board's RealityKit scene. Add `root` to a `RealityView` (or a `RealityRenderer`),
/// call `advance(by:)` every frame, `show(_:)` whenever the holes change and set
/// `highlight` to ring the hole being checked.
///
/// A change redraws only the tiles it touches, each into new textures, and then all of them
/// take their new textures in one step: no frame shows a hole open in one tile and whole in
/// the next, or its opening without its normals. (`replace(using:)` would allocate a new
/// texture each time just the same, and show it whenever it lands.)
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
    /// The hole being checked, ringed at once: nothing is redrawn.
    @ObservationIgnored public var highlight: BoardHighlight? {
        didSet { if highlight != oldValue { placeHighlight() } }
    }

    /// Makes a texture from a drawn image. Tests put in one that fails.
    @ObservationIgnored var make: @MainActor (CGImage, TextureResource.CreateOptions) async throws -> TextureResource = {
        try await TextureResource(image: $0, options: $1)
    }
    @ObservationIgnored let painter: BoardPainter
    @ObservationIgnored let grid: TileGrid
    @ObservationIgnored private(set) var tiles: [CardTile] = []
    /// How many changes have reached the card: a test counts them.
    @ObservationIgnored private(set) var changes = 0
    @ObservationIgnored private let assets: BoardAssets
    @ObservationIgnored private let pivot = Entity()
    @ObservationIgnored private let highlightEntity: ModelEntity
    /// The ring's mesh for the gauge it was last made for.
    @ObservationIgnored private var highlightMesh: (gauge: Double, mesh: MeshResource)?
    /// The holes every tile shows.
    @ObservationIgnored private var shown: [BoardHole] = []
    @ObservationIgnored private var lastSwap = ContinuousClock.now
    @ObservationIgnored private var wanted: [BoardHole]?
    @ObservationIgnored private var drawing = false
    @ObservationIgnored private var drawer: Task<Void, Never>?
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    private var aspect: Double { viewSize.height > 0 ? viewSize.width / viewSize.height : 1 }

    /// The ring round the hole being checked is drawn in `highlightColour`, unlit, so it reads
    /// the same however the card is turned.
    public init(assets: BoardAssets, highlightColour: CGColor) async throws {
        self.assets = assets
        painter = BoardPainter(assets: assets)
        grid = TileGrid(card: BoardPrint.cardRect)
        for index in grid.indices {
            let region = grid.region(index)
            let images = try await painter.drawTile(region, holes: [])
            let textures = TileTextures(colour: try await TextureResource(image: images.colour, options: Self.options(.color)),
                                        normal: try await TextureResource(image: images.normal, options: Self.options(.normal)))
            tiles.append(CardTile(region: region, mesh: try grid.mesh(index, segments: 1) { _ in 0 }, textures: textures,
                                  roughness: try await TextureResource(image: try await painter.roughness(region), options: Self.options(.scalar))))
        }
        let backerImages = try await painter.backer()
        let studio = try await EnvironmentResource(equirectangular: assets.environment, options: .init(samplingQuality: .normal, compression: .none))
        let hardboard = (normal: try await TextureResource(image: assets.backerNormal, options: Self.options(.normal)),
                         roughness: try await TextureResource(image: assets.backerRoughness, options: Self.options(.scalar)))

        var ring = UnlitMaterial()
        ring.color = .init(tint: .white, texture: .init(try await TextureResource(image: try Self.swatch(highlightColour), options: Self.options(.color))))
        ring.blending = .transparent(opacity: 0.9)
        highlightEntity = ModelEntity(mesh: try BoardHighlight.ring(radius: 1, width: BoardHighlight.width), materials: [ring])
        highlightEntity.isEnabled = false
        highlightEntity.components.set(DynamicLightShadowComponent(castsShadow: false))

        var board = PhysicallyBasedMaterial()
        board.baseColor = .init(tint: .white, texture: .init(try await TextureResource(image: backerImages.board, options: Self.options(.color)),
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
        shaded.baseColor = .init(tint: .white, texture: .init(try await TextureResource(image: backerImages.shade, options: Self.options(.color)),
                                                               sampler: Self.sampler(repeating: true)))
        shaded.textureCoordinateTransform = .init(scale: SIMD2(Float(BoardPrint.cardWidth), Float(BoardPrint.cardHeight)) / 1000 / tile)
        let shade = ModelEntity(mesh: .generatePlane(width: Float(BoardPrint.cardWidth / 1000), height: Float(BoardPrint.cardHeight / 1000)),
                                materials: [shaded])
        shade.position.z = -0.0029

        let light = Entity()
        light.components.set(ImageBasedLightComponent(source: .single(studio), intensityExponent: Self.studioExposure))
        for model in tiles.map(\.entity) + [backer, shade] {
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
        tiles.forEach { pivot.addChild($0.entity) }
        pivot.addChild(highlightEntity)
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

    /// Draws these holes, off the main actor; a newer call replaces one not yet drawn.
    public func show(_ holes: [BoardHole]) {
        wanted = holes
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

    /// Takes the latest wish, no sooner than `swapInterval` after the last swap, and brings the
    /// card to it; until no wish is left.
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
            guard next != shown else { continue }
            do {
                try await change(to: next)
            } catch {
                failure = String(describing: error)
            }
        }
        drawing = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// Redraws the tiles whose holes differ into new textures, then shows them all in one
    /// step. A tile's record changes only with its textures, so after a failure every tile
    /// still holds what it claims, and the next try redraws what is missing.
    private func change(to holes: [BoardHole]) async throws {
        let wanted = tiles.map { tile in holes.filter { assets.stamp(for: $0).rect.intersects(tile.region) } }
        var ready: [(tile: Int, textures: TileTextures)] = []
        for index in tiles.indices where tiles[index].holes != wanted[index] {
            let images = try await painter.drawTile(tiles[index].region, holes: wanted[index])
            ready.append((index, TileTextures(colour: try await make(images.colour, Self.options(.color)),
                                              normal: try await make(images.normal, Self.options(.normal)))))
        }
        for (index, textures) in ready {
            tiles[index].show(textures, holding: wanted[index])
        }
        shown = holes
        changes += 1
        lastSwap = .now
    }

    /// Rings the hole being checked, just in front of the card; a new gauge gets a new mesh.
    private func placeHighlight() {
        guard let highlight else {
            highlightEntity.isEnabled = false
            return
        }
        if highlightMesh?.gauge != highlight.gauge {
            do {
                let mesh = try BoardHighlight.ring(radius: highlight.radius, width: BoardHighlight.width)
                highlightMesh = (highlight.gauge, mesh)
                highlightEntity.model?.mesh = mesh
            } catch {
                failure = String(describing: error)
                return
            }
        }
        highlightEntity.position = SIMD3(Float(highlight.centre.x / 1000), Float(highlight.centre.y / 1000), 0.0003)
        highlightEntity.isEnabled = true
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

    /// One pixel of `colour`: materials take colours as UIColor or NSColor, a texture on either.
    static func swatch(_ colour: CGColor) throws -> CGImage {
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw BoardAssets.LoadError.unreadable("a swatch") }
        context.setFillColor(colour)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        return try CardTextures.image(context)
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
