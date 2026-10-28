// The one mark the board draws over the card: a thin ring round the hole being checked,
// just outside its scoring gauge. The group's centre and regions stay in Analys; on the
// board they buried the card. The ring is a small mesh moved to the hole, so picking a
// hole redraws no texture.

import Foundation
import RealityKit
import TraffbildCore

/// The hole being checked: where it is and the gauge it is scored with.
public struct BoardHighlight: Sendable, Hashable {
    public var centre: Point
    /// The scoring gauge's radius, mm: the ring sits just outside it.
    public var gauge: Double

    public init(centre: Point, gauge: Double) {
        self.centre = centre
        self.gauge = gauge
    }

    /// How far outside the gauge the ring's middle runs, and how wide it is, mm.
    static let gap = 1.6
    static let width = 0.45

    /// The ring's middle, mm from the hole's centre.
    var radius: Double { gauge + Self.gap }
}

extension BoardHighlight {
    /// A flat ring round the origin facing +z, `radius` (its middle) and `width` in mm, the
    /// mesh in metres.
    @MainActor
    static func ring(radius: Double, width: Double, segments: Int = 120) throws -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for k in 0..<segments {
            let angle = Double(k) / Double(segments) * 2 * .pi
            for r in [radius - width / 2, radius + width / 2] {
                positions.append(SIMD3(Float(r * cos(angle) / 1000), Float(r * sin(angle) / 1000), 0))
            }
            // Inner and outer of this step and the next, counter-clockwise seen from +z.
            let (inner, outer) = (UInt32(2 * k), UInt32(2 * k + 1))
            let (nextInner, nextOuter) = (UInt32(2 * ((k + 1) % segments)), UInt32(2 * ((k + 1) % segments) + 1))
            indices += [inner, outer, nextOuter, inner, nextOuter, nextInner]
        }
        var descriptor = MeshDescriptor(name: "highlight")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals([SIMD3<Float>](repeating: [0, 0, 1], count: positions.count))
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
