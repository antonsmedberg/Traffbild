// The card cut into tiles for its textures. Each tile is drawn, uploaded and swapped on its
// own, so a hole that comes or goes redraws only the tiles its torn mark touches, and the
// card can be sharp enough to zoom into: the whole card twice over, for a double buffer, at
// 16 px/mm was 432 MB of GPU memory on the Mac.

import CoreGraphics
import RealityKit
import TraffbildCore

/// Where the card's tiles lie, in mm from the target centre (y up).
struct TileGrid: Sendable, Hashable {
    static let columns = 4
    static let rows = 4
    /// How far each tile's texture reaches past its share of the card, mm: filtering at its
    /// edge then reads the same pixels the neighbour shows, so no seam opens between them.
    static let gutter = 0.5
    /// The print and the torn holes at 16 px/mm: zoomed in eight times on a phone a
    /// millimetre spans about 32 pixels, so each texel covers two. The normals carry the
    /// paper's fibre and the torn edge at half that, and the roughness, which no hole
    /// changes, at a quarter.
    static let colourPixelsPerMM = 16.0
    static let normalPixelsPerMM = 8.0
    static let roughnessPixelsPerMM = 4.0

    /// The card's rectangle.
    let card: CGRect

    var count: Int { Self.columns * Self.rows }
    var indices: Range<Int> { 0..<count }

    /// The part of the card tile `index` shows, counted from the bottom left, row by row.
    func share(_ index: Int) -> CGRect {
        let width = card.width / Double(Self.columns), height = card.height / Double(Self.rows)
        return CGRect(x: card.minX + Double(index % Self.columns) * width, y: card.minY + Double(index / Self.columns) * height,
                      width: width, height: height)
    }

    /// What tile `index`'s texture covers: its share and the gutter round it.
    func region(_ index: Int) -> CGRect {
        share(index).insetBy(dx: -Self.gutter, dy: -Self.gutter)
    }

    /// A texture's width and height in pixels for any tile, at `pixelsPerMM`.
    func pixels(_ pixelsPerMM: Double) -> (width: Int, height: Int) {
        let region = region(0)
        return (Int((region.width * pixelsPerMM).rounded()), Int((region.height * pixelsPerMM).rounded()))
    }
}

extension TileGrid {
    /// The mesh of tile `index`: its share of the card as a grid of `segments` x `segments`
    /// quads at `height(x, y)` mm in front of the card's plane, metres, facing +z, the
    /// texture's region mapped onto it the way `generatePlane` maps a whole texture (u right,
    /// v up, tangents along +x).
    @MainActor
    func mesh(_ index: Int, segments: Int, height: (Point) -> Double) throws -> MeshResource {
        let share = share(index), region = region(index)
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], tangents: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = []
        let step = 0.01
        for row in 0...segments {
            for column in 0...segments {
                let p = Point(x: share.minX + share.width * Double(column) / Double(segments),
                              y: share.minY + share.height * Double(row) / Double(segments))
                let h = height(p)
                // The surface's slope, from small steps either way.
                let dx = (height(Point(x: p.x + step, y: p.y)) - height(Point(x: p.x - step, y: p.y))) / (2 * step)
                let dy = (height(Point(x: p.x, y: p.y + step)) - height(Point(x: p.x, y: p.y - step))) / (2 * step)
                positions.append(SIMD3(Float(p.x / 1000), Float(p.y / 1000), Float(h / 1000)))
                normals.append(simd_normalize(SIMD3(Float(-dx), Float(-dy), 1)))
                tangents.append(simd_normalize(SIMD3(1, 0, Float(dx))))
                uvs.append(SIMD2(Float((p.x - region.minX) / region.width), Float((p.y - region.minY) / region.height)))
            }
        }
        var indices: [UInt32] = []
        let across = UInt32(segments + 1)
        for row in 0..<UInt32(segments) {
            for column in 0..<UInt32(segments) {
                let a = row * across + column, b = a + 1, c = a + across + 1, d = a + across
                indices += [a, b, c, a, c, d]
            }
        }
        var descriptor = MeshDescriptor(name: "tile \(index)")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.tangents = MeshBuffers.Tangents(tangents)
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
