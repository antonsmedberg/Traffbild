// The 3D board rendered offscreen on the Mac with RealityKit: a hole shows the dark backer
// through the card, at the very point the pose maths puts it, straight and tilted.

import CoreGraphics
import Metal
import RealityKit
import Testing
import TraffbildCore
@testable import TraffbildBoard

/// The app's region blue (Theme.swift `Ink.region`), which rings the hole being checked.
let testHighlight = CGColor(srgbRed: 0x3B / 255, green: 0x82 / 255, blue: 0xC4 / 255, alpha: 1)

/// Renders the scene from its camera into a `side` x `side` sRGB image.
@MainActor
func render(_ scene: BoardScene, side: Int = 640) async throws -> CGImage {
    let renderer = try RealityRenderer()
    renderer.entities.append(contentsOf: [scene.root])
    renderer.activeCamera = scene.camera
    renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0.05, alpha: 1))
    renderer.cameraSettings.isToneMappingEnabled = true
    let device = try #require(MTLCreateSystemDefaultDevice())
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: side, height: side, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    let texture = try #require(device.makeTexture(descriptor: descriptor))
    let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
    // A few frames, so the shadow map and the light have settled.
    for _ in 0..<3 {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            do {
                try renderer.updateAndRender(deltaTime: 1.0 / 60, cameraOutput: output, onComplete: { _ in done.resume() })
            } catch {
                done.resume(throwing: error)
            }
        }
    }
    renderer.entities.removeAll()
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    texture.getBytes(&bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    let image = bytes.withUnsafeMutableBytes { buffer in
        CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue)?.makeImage()
    }
    return try #require(image)
}

/// Luminance (0-1, of the sRGB values) of the pixel under a view point.
func luminance(_ image: CGImage, at point: CGPoint) -> Double {
    var pixel = [UInt8](repeating: 0, count: 4)
    pixel.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: -point.x.rounded(.down), y: point.y.rounded(.down) - Double(image.height) + 1,
                                        width: Double(image.width), height: Double(image.height)))
    }
    return (0.2126 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[2])) / 255
}

@Suite("The 3D board, rendered")
@MainActor
struct BoardSceneTests {
    static let holes = [BoardHole(centre: Point(x: -90, y: 95), caliber: 5.6, variant: 0),
                        BoardHole(centre: Point(x: 95, y: -90), caliber: 9, variant: 3),
                        BoardHole(centre: Point(x: 30, y: 40), caliber: 5.6, variant: 1)]

    @Test("a hole shows the dark backer at the point the pose maths puts it, straight and tilted", arguments: [
        BoardPose.straight, BoardPose(pitch: 0.4, yaw: -0.5), BoardPose(pitch: -0.3, yaw: 0.6, zoom: 2.2, pan: SIMD2(0.07, -0.075)),
    ])
    func seeThrough(pose: BoardPose) async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let side = 640
        let size = CGSize(width: side, height: side)
        scene.viewSize = size
        scene.show(Self.holes)
        await scene.drawn()
        scene.target = pose
        scene.settle()
        let image = try await render(scene, side: side)
        Attachment.record(image, named: "board-\(Int(pose.pitch * 100))-\(Int(pose.yaw * 100))-\(Int(pose.zoom * 10))", as: .png)
        #expect(scene.failure == nil)

        /// The lightness under a card point, if it is in view.
        func lightness(_ point: Point) -> Double? {
            scene.pose.viewPoint(of: point, in: size).flatMap { p in
                (0..<Double(side)).contains(p.x) && (0..<Double(side)).contains(p.y) ? luminance(image, at: p) : nil
            }
        }
        // Each hole on the paper against the paper next to it, and the same place mirrored, which has no hole.
        var checked = 0
        for hole in Self.holes.prefix(2) {
            guard let opening = lightness(hole.centre), let paper = lightness(Point(x: hole.centre.x * 0.93, y: hole.centre.y * 0.93))
            else { continue }
            checked += 1
            #expect(opening < 0.45 * paper, "the hole at \(hole.centre) is \(opening), the paper \(paper)")
            if let mirrored = lightness(Point(x: hole.centre.x, y: -hole.centre.y)) {
                #expect(mirrored > 0.8 * paper, "the card at the mirrored point is \(mirrored), the paper \(paper)")
            }
        }
        #expect(checked > 0, "no hole in view")
    }

    @Test("each card shows its own outline: the board through its cut corners, its paper inside", arguments: BoardSheet.allCases)
    func sheets(sheet: BoardSheet) async throws {
        let scene = try await BoardScene(assets: try assets(for: sheet), highlightColour: testHighlight)
        let side = 640
        let size = CGSize(width: side, height: side)
        scene.viewSize = size
        scene.show(Self.holes)
        await scene.drawn()
        scene.target = BoardPose(pitch: 0.12, yaw: -0.18)
        scene.settle()
        let image = try await render(scene, side: side)
        Attachment.record(image, named: "board-\(sheet.rawValue)", as: .png)
        #expect(scene.failure == nil)
        func lightness(_ point: Point) throws -> Double { luminance(image, at: try #require(scene.pose.viewPoint(of: point, in: size))) }
        let paper = try lightness(Point(x: 0, y: 115))
        // 4 mm in from each corner along its diagonal: in the cut on every card but GESAB.
        for (sx, sy) in [(1.0, 1.0), (-1.0, 1.0), (-1.0, -1.0), (1.0, -1.0)] {
            let corner = try lightness(Point(x: sx * (sheet.size.width / 2 - 2.8), y: sy * (sheet.size.height / 2 - 2.8)))
            if sheet.chamfer > 0 {
                #expect(corner < 0.6 * paper, "\(sheet.name): the cut corner is \(corner), the paper \(paper)")
            } else {
                #expect(corner > 0.8 * paper, "\(sheet.name): the square corner is \(corner), the paper \(paper)")
            }
        }
    }

    @Test("under the studio light each card shows its own paper colour, and the print is near black", arguments: [BoardSheet.gesab, .kruegerOrange])
    func trueColours(sheet: BoardSheet) async throws {
        let assets = try assets(for: sheet)
        let scene = try await BoardScene(assets: assets, highlightColour: testHighlight)
        let side = 640
        let size = CGSize(width: side, height: side)
        scene.viewSize = size
        scene.settle()
        let image = try await render(scene, side: side)
        /// The mean sRGB, 0-255, of a 6 mm square round a card point (off the printed figures).
        func colour(around centre: Point) throws -> [Double] {
            var sums = [0.0, 0.0, 0.0]
            var count = 0.0
            for dx in stride(from: -3.0, through: 3, by: 0.5) {
                for dy in stride(from: -3.0, through: 3, by: 0.5) {
                    let p = try #require(scene.pose.viewPoint(of: Point(x: centre.x + dx, y: centre.y + dy), in: size))
                    var pixel = [UInt8](repeating: 0, count: 4)
                    pixel.withUnsafeMutableBytes { buffer in
                        CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                            .draw(image, in: CGRect(x: -p.x.rounded(.down), y: p.y.rounded(.down) - Double(side) + 1, width: Double(side), height: Double(side)))
                    }
                    for k in 0..<3 { sums[k] += Double(pixel[k]) }
                    count += 1
                }
            }
            return sums.map { $0 / count }
        }
        let paper = try #require(assets.paperColour.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components)
        for point in [Point(x: 70, y: 90), Point(x: -90, y: -70)] {
            let shown = try colour(around: point)
            #expect((0..<3).allSatisfy { abs(shown[$0] - paper[$0] * 255) < 15 }, "\(sheet.name) paper at \(point) shows \(shown), its colour \(paper.map { $0 * 255 })")
        }
        for point in [Point(x: 40, y: 40), Point(x: -45, y: -35)] {
            let shown = try colour(around: point)
            #expect(shown.allSatisfy { $0 < 50 }, "the ink at \(point) shows \(shown)")
        }
    }

    @Test("of three changes asked at once, the last is drawn, at most twice, and it is what shows")
    func latestWins() async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let size = CGSize(width: 640, height: 640)
        scene.viewSize = size
        scene.settle()
        let a = [BoardHole(centre: Point(x: -90, y: 95), caliber: 5.6, variant: 0)]
        let b = [BoardHole(centre: Point(x: 95, y: -90), caliber: 9, variant: 3)]
        let c = [BoardHole(centre: Point(x: 90, y: 95), caliber: 9, variant: 5)]
        let before = scene.changes
        scene.show(a)
        scene.show(b)
        scene.show(c)
        await scene.drawn()
        let changes = scene.changes - before
        #expect((1...2).contains(changes), "the card was changed \(changes) times")
        let image = try await render(scene)
        func lightness(_ point: Point) throws -> Double { luminance(image, at: try #require(scene.pose.viewPoint(of: point, in: size))) }
        let paper = try lightness(Point(x: 90 * 0.93, y: 95 * 0.93))
        #expect(try lightness(c[0].centre) < 0.45 * paper, "the last change's hole is not open")
        for earlier in a + b {
            #expect(try lightness(earlier.centre) > 0.8 * paper, "the hole at \(earlier.centre), asked for earlier, shows")
        }
    }

    @Test("held, the card is drawn where the fingers have it; let go, it springs to rest; the phone's lean is added as drawn")
    func holdAndRelease() async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let held = BoardPose(pitch: 0.5, roll: -0.3, zoom: 9)
        scene.hold(held)
        for _ in 0..<30 { scene.advance(by: 1.0 / 60) }
        #expect(scene.pose == held && !scene.isStraight)
        scene.target = .straight
        scene.release()
        #expect(scene.isStraight)
        for _ in 0..<120 { scene.advance(by: 1.0 / 60) }
        #expect(scene.pose == .straight)
        scene.lean = SIMD2(0.02, -0.01)
        scene.advance(by: 1.0 / 60)
        #expect(scene.pose == BoardPose(pitch: 0.02, yaw: -0.01) && scene.motion.pose == .straight)
        // Another card's scene carries on where this one is.
        let next = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        scene.hold(BoardPose(yaw: 0.3, zoom: 2))
        next.takeOver(from: scene)
        next.advance(by: 1.0 / 60)
        #expect(abs(next.pose.pitch - 0.02) < 1e-12 && abs(next.pose.yaw - 0.29) < 1e-12 && next.pose.zoom == 2 && !next.isStraight)
    }

    @Test("once stopped, the board draws nothing more, and waiting for it returns")
    func stop() async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let before = await scene.painter.tileDraws
        scene.show([BoardHole(centre: Point(x: -90, y: 95), caliber: 5.6, variant: 0)])
        scene.stop()
        await scene.drawn()
        #expect(await scene.painter.tileDraws == before)
    }

    @Test("a failed upload leaves no tile claiming its holes: the next try draws them again, and they show")
    func failedUpload() async throws {
        struct Refused: Error {}
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let size = CGSize(width: 640, height: 640)
        scene.viewSize = size
        scene.settle()
        let holes = [BoardHole(centre: Point(x: -90, y: 95), caliber: 5.6, variant: 0)]
        scene.make = { _, _ in throw Refused() }
        scene.show(holes)
        await scene.drawn()
        #expect(scene.failure != nil)
        #expect(scene.tiles.allSatisfy { $0.holes.isEmpty }, "a tile claims holes its textures never got")
        let draws = await scene.painter.tileDraws
        scene.make = { try await TextureResource(image: $0, options: $1) }
        scene.show(holes)
        await scene.drawn()
        #expect(await scene.painter.tileDraws > draws, "the hole was not drawn again")
        let image = try await render(scene)
        let paper = luminance(image, at: try #require(scene.pose.viewPoint(of: Point(x: -90 * 0.93, y: 95 * 0.93), in: size)))
        #expect(luminance(image, at: try #require(scene.pose.viewPoint(of: holes[0].centre, in: size))) < 0.45 * paper)
    }

    @Test("a change redraws only the tiles the moved hole's torn mark reaches, before and after")
    func onlyTouchedTiles() async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        scene.show(Self.holes)
        await scene.drawn()
        let before = await scene.painter.tileDraws
        var moved = Self.holes
        moved[2].centre = Point(x: 33, y: 41)
        scene.show(moved)
        await scene.drawn()
        let touched = scene.grid.indices.filter { index in
            [Self.holes[2], moved[2]].contains { boardAssets.stamp(for: $0).rect.intersects(scene.grid.region(index)) }
        }
        #expect(await scene.painter.tileDraws - before == touched.count)
        #expect(touched.count < scene.grid.count / 2)
    }

    @Test("at 16 px/mm the card's textures hold the card once, in tiles")
    func textureMemory() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        // RealityKit's own start, a few hundred MB the first time in a process, is not the board's.
        _ = try await TextureResource(image: try BoardScene.swatch(testHighlight), options: BoardScene.options(.color))
        let start = device.currentAllocatedSize
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let made = device.currentAllocatedSize - start
        var random = SeededRandom(seed: 6)
        var holes: [BoardHole] = []
        for k in 0..<12 {
            if holes.count == 5 { holes.removeFirst() }
            holes.append(BoardHole(centre: Point(x: random.next(in: -110, 110), y: random.next(in: -110, 110)), caliber: k % 2 == 0 ? 5.6 : 9, variant: k))
            scene.show(holes)
            await scene.drawn()
        }
        #expect(scene.failure == nil)
        // Colour and normals per tile and its fixed roughness, each a third more for its mipmaps.
        let colour = scene.grid.pixels(TileGrid.colourPixelsPerMM), normal = scene.grid.pixels(TileGrid.normalPixelsPerMM)
        let rough = scene.grid.pixels(TileGrid.roughnessPixelsPerMM)
        let bytes = Double(scene.tiles.count * (4 * colour.width * colour.height + 4 * normal.width * normal.height + rough.width * rough.height)) * 4 / 3
        let report = """
            The card's tiles: \(Int(bytes / 1_048_576)) MB with mipmaps (colour \(colour.width) x \(colour.height), normals \(normal.width) x \(normal.height), \
            roughness \(rough.width) x \(rough.height), \(scene.tiles.count) tiles).
            The device allocated \(made / 1_048_576) MB making the scene (the tiles, the hardboard and the studio light).
            """
        // The device's count takes in whatever other tests allocate meanwhile, so it is only
        // recorded; run this test alone to read it.
        Attachment.record(report, named: "board-texture-memory.txt")
        #expect(bytes < 140 * 1_048_576, "\(report)")
    }

    @Test("zoomed in on the paper, the tiles meet without a crack or a seam", arguments: [
        (join: Point(x: 63, y: 110), vertical: true), (join: Point(x: 110, y: 64.75), vertical: false),
    ])
    func tilesMeet(join: Point, vertical: Bool) async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let side = 800
        let size = CGSize(width: side, height: side)
        scene.viewSize = size
        scene.target = BoardPose(zoom: 8, pan: SIMD2(-join.x, -join.y) / 1000)
        scene.settle()
        let image = try await render(scene, side: side)
        Attachment.record(image, named: "board-tile-join-\(vertical ? "vertical" : "horizontal")", as: .png)
        // The mean lightness along 8 mm of the join, and along lines 0.4 and 0.8 mm either side.
        func mean(offset: Double) throws -> Double {
            let samples = try stride(from: -4.0, through: 4, by: 0.05).map { along -> Double in
                let point = vertical ? Point(x: join.x + offset, y: join.y + along) : Point(x: join.x + along, y: join.y + offset)
                return luminance(image, at: try #require(scene.pose.viewPoint(of: point, in: size)))
            }
            return samples.reduce(0, +) / Double(samples.count)
        }
        let beside = try [-0.8, -0.4, 0.4, 0.8].map { try mean(offset: $0) }
        let onJoin = try mean(offset: 0)
        #expect(beside.allSatisfy { abs($0 - onJoin) < 0.02 }, "the join is \(onJoin), beside it \(beside)")
    }

    @Test("turned and close, the card shows its cut edge, and it shades the board round it")
    func edgeAndShadow() async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let side = 800
        let size = CGSize(width: side, height: side)
        scene.viewSize = size
        // The right edge turned toward the camera, in the middle of the view.
        let edge = BoardPrint.cardWidth / 2
        scene.target = BoardPose(pitch: 0.15, yaw: -0.55, zoom: 6, pan: SIMD2(-0.126, -0.01))
        scene.settle()
        let image = try await render(scene, side: side)
        Attachment.record(image, named: "board-edge", as: .png)
        #expect(scene.failure == nil)
        /// The lightness under a point of the board's plane, 3 mm behind the card's.
        func board(_ x: Double, _ y: Double) throws -> Double {
            let world = scene.pose.transform * SIMD4(x / 1000, y / 1000, -0.003, 1)
            let depth = BoardPose.distance - world.z
            let t = tan(scene.pose.fieldOfView(aspect: 1) / 2)
            let p = CGPoint(x: (world.x / depth / t + 1) / 2 * Double(side), y: (1 - world.y / depth / t) / 2 * Double(side))
            try #require((0..<Double(side)).contains(p.x) && (0..<Double(side)).contains(p.y))
            return luminance(image, at: p)
        }
        // Beside the card the board lies in its shadow; 18 mm out, six times the shadow's
        // softness, it is lit.
        let near = try (0..<5).map { try board(edge + 2.5, Double($0) * 4) }.reduce(0, +) / 5
        let far = try (0..<5).map { try board(edge + 18, Double($0) * 4) }.reduce(0, +) / 5
        #expect(near < 0.85 * far, "the board beside the card is \(near), 18 mm out \(far)")
    }

    @Test("close up, a hole in the black shows its torn white fibre against the ink")
    func closeUp() async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let side = 900
        let size = CGSize(width: side, height: side)
        scene.viewSize = size
        let hole = Self.holes[2]
        scene.show(Self.holes)
        await scene.drawn()
        scene.target = BoardPose(pitch: 0.12, yaw: -0.2, zoom: 7, pan: SIMD2(-0.03, -0.04))
        scene.settle()
        let image = try await render(scene, side: side)
        Attachment.record(image, named: "board-close-up", as: .png)
        func lightness(_ point: Point) throws -> Double { luminance(image, at: try #require(scene.pose.viewPoint(of: point, in: size))) }
        let r = hole.caliber / 2
        let ink = try lightness(Point(x: hole.centre.x + 3 * r, y: hole.centre.y - 3 * r))
        let fibre = try (0..<72).map { k -> Double in
            let angle = Double(k) * .pi / 36
            return try (10...14).map { try lightness(Point(x: hole.centre.x + Double($0) / 10 * r * cos(angle), y: hole.centre.y + Double($0) / 10 * r * sin(angle))) }.max() ?? 0
        }.max() ?? 0
        #expect(fibre > ink + 0.3, "the brightest fibre is \(fibre), the ink \(ink)")
        #expect(try lightness(hole.centre) < fibre - 0.3)
    }

    @Test("the hole being checked gets a thin ring outside its gauge, and nothing else is drawn over the card")
    func highlight() async throws {
        let scene = try await BoardScene(assets: boardAssets, highlightColour: testHighlight)
        let side = 900
        let size = CGSize(width: side, height: side)
        scene.viewSize = size
        let hole = Self.holes[1]
        scene.show(Self.holes)
        await scene.drawn()
        scene.target = BoardPose(pitch: 0.1, yaw: 0.15, zoom: 4, pan: SIMD2(-0.085, 0.08))
        scene.settle()
        let plain = try await render(scene, side: side)
        let highlight = BoardHighlight(centre: hole.centre, gauge: gauge(for: hole.caliber) / 2)
        scene.highlight = highlight
        let ringed = try await render(scene, side: side)
        Attachment.record(ringed, named: "board-highlight", as: .png)
        #expect(scene.failure == nil)
        func change(_ point: Point) throws -> Double {
            let p = try #require(scene.pose.viewPoint(of: point, in: size))
            return abs(luminance(ringed, at: p) - luminance(plain, at: p))
        }
        // On the ring: every one of 24 points round it changes; 3 mm further out, none does.
        let onRing = try (0..<24).map { k -> Double in
            let angle = Double(k) * .pi / 12
            return try change(Point(x: hole.centre.x + highlight.radius * cos(angle), y: hole.centre.y + highlight.radius * sin(angle)))
        }
        #expect(onRing.allSatisfy { $0 > 0.08 }, "the ring changed the card by \(onRing.min() ?? 0) at least")
        let outside = try (0..<24).map { k -> Double in
            let angle = Double(k) * .pi / 12
            return try change(Point(x: hole.centre.x + (highlight.radius + 3) * cos(angle), y: hole.centre.y + (highlight.radius + 3) * sin(angle)))
        }
        #expect(outside.allSatisfy { $0 < 0.01 }, "3 mm outside the ring the card changed by \(outside.max() ?? 0)")
        // Taken away, the card is as it was.
        scene.highlight = nil
        let after = try await render(scene, side: side)
        let p = try #require(scene.pose.viewPoint(of: Point(x: hole.centre.x + highlight.radius, y: hole.centre.y), in: size))
        #expect(abs(luminance(after, at: p) - luminance(plain, at: p)) < 0.01)
    }
}
