// The board's assets, rendered in Blender by the web project (`swift scripts/target.swift ios`)
// and described by their manifest: tileable paper and hardboard, a torn-hole decal atlas
// and a studio environment with a raking strip.

import CoreGraphics
import Foundation
import ImageIO

/// The board's images, decoded and ready to draw. Colour maps keep their sRGB; data maps
/// (normals, roughness, the opening mask) are re-tagged as device spaces so that drawing
/// them never converts their numbers.
public struct BoardAssets: Sendable {
    /// One torn hole in the atlas: its calibre and its square in the atlas's pixels.
    public struct Cell: Sendable, Hashable {
        public var caliber: Double
        public var rect: CGRect
    }

    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(String)
        case missing(String)

        public var description: String {
            switch self {
            case .unreadable(let file): "Could not read \(file)"
            case .missing(let entry): "The manifest has no \(entry)"
            }
        }
    }

    /// Torn shapes per calibre: holes take them in turn, so a card shows no shape twice.
    public static let variants = 8

    /// The card these assets draw: its outline, and the paper below.
    public let sheet: BoardSheet
    public let paperAlbedo: CGImage
    /// The sheet's flat colour, the paper albedo's mean.
    public let paperColour: CGColor
    public let paperNormal: CGImage
    public let paperRoughness: CGImage
    /// The paper tiles' side, mm.
    public let paperTile: Double
    public let backerAlbedo: CGImage
    public let backerNormal: CGImage
    public let backerRoughness: CGImage
    /// The hardboard tiles' side, mm.
    public let backerTile: Double
    /// The hardboard's colour on the range photos (measured through the holes), and in the
    /// shade of the card's wall.
    public let backerColour: CGColor
    public let backerShade: CGColor
    /// The hole atlas: marks to draw over the print, the opening to cut, and the torn fibre's normals.
    public let holeAlbedo: CGImage
    public let holeOpening: CGImage
    public let holeNormal: CGImage
    /// The side of an atlas cell, mm; a hole's centre is its cell's centre.
    public let cellSize: Double
    public let cells: [Cell]
    /// The studio, linear and equirectangular, for image-based light.
    public let environment: CGImage

    /// Reads and decodes the assets for `sheet` away from the caller's actor: about 12 MB
    /// of images.
    @concurrent
    public static func load(from directory: URL, sheet: BoardSheet) async throws -> BoardAssets {
        try BoardAssets(directory: directory, sheet: sheet)
    }

    /// Reads the manifest and the images it names for `sheet` from `directory`.
    public init(directory: URL, sheet: BoardSheet) throws {
        self.sheet = sheet
        let manifest: Manifest
        do {
            manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: directory.appendingPathComponent("manifest.json")))
        } catch {
            throw LoadError.unreadable("manifest.json: \(error)")
        }
        guard let paper = manifest.paper[sheet.rawValue] else { throw LoadError.missing("paper \(sheet.rawValue)") }
        func tile(_ file: String) throws -> Double {
            guard let side = manifest.files.first(where: { $0.file == file })?.tileMM else { throw LoadError.missing("tile size of \(file)") }
            return side
        }
        func image(_ file: String) throws -> CGImage {
            let url = directory.appendingPathComponent(file)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { throw LoadError.unreadable(file) }
            return image
        }
        // Re-tagged, then drawn once into a bitmap of the same space and kept: the numbers stay
        // as they are, and every later draw reads pixels. The re-tagged copy alone kept no
        // decoded pixels, so each redraw of the card (each hole moved or added) inflated its PNG
        // again: half the CPU time while a hole was dragged (Time Profiler, 30 Oct 2026). The
        // maps are 8-bit; one with alpha is kept premultiplied, which draws the same.
        func data(_ file: String) throws -> CGImage {
            let decoded = try image(file)
            let gray = decoded.colorSpace?.model == .monochrome
            let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
            let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(decoded.alphaInfo)
            let alpha: CGImageAlphaInfo = gray ? .none : opaque ? .noneSkipLast : .premultipliedLast
            guard let retagged = decoded.copy(colorSpace: space),
                  let context = CGContext(data: nil, width: retagged.width, height: retagged.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: alpha.rawValue)
            else { throw LoadError.unreadable(file) }
            context.setBlendMode(.copy)
            context.draw(retagged, in: CGRect(x: 0, y: 0, width: retagged.width, height: retagged.height))
            guard let bitmap = context.makeImage() else { throw LoadError.unreadable(file) }
            return bitmap
        }
        let atlas = manifest.holeAtlas
        paperAlbedo = try image(paper.albedo)
        paperNormal = try data(paper.normal)
        paperRoughness = try data(paper.roughness)
        paperTile = try tile(paper.albedo)
        backerAlbedo = try image(manifest.backer.albedo)
        backerNormal = try data(manifest.backer.normal)
        backerRoughness = try data(manifest.backer.roughness)
        backerTile = try tile(manifest.backer.albedo)
        func colour(_ hex: String) throws -> CGColor {
            guard hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else { throw LoadError.missing("a colour in \(hex)") }
            return CGColor(srgbRed: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255, alpha: 1)
        }
        paperColour = try colour(paper.colour)
        backerColour = try colour(manifest.backer.colourThroughHole)
        backerShade = try colour(manifest.backer.shadeUnderWall)
        holeAlbedo = try image(atlas.albedo)
        holeOpening = try data(atlas.opening)
        holeNormal = try data(atlas.normal)
        cellSize = atlas.cellMM
        cells = try atlas.cells.map { cell in
            guard cell.rectPixels.count == 4 else { throw LoadError.missing("a square for cell \(cell.variant)") }
            let r = cell.rectPixels
            return Cell(caliber: cell.caliber, rect: CGRect(x: r[0], y: r[1], width: r[2], height: r[3]))
        }
        environment = try image(manifest.environment.file)
        for centreFire in [false, true] where cells.filter({ ($0.caliber > 6) == centreFire }).count < Self.variants {
            throw LoadError.missing("\(Self.variants) holes for \(centreFire ? "centre-fire" : ".22")")
        }
    }

    /// The atlas cell for a hole of `caliber` and `variant`, and how much it is scaled: a
    /// .32 or .38 hole is the 9 mm shape at its own size.
    func cell(caliber: Double, variant: Int) -> (cell: Cell, scale: Double) {
        let family = cells.filter { ($0.caliber > 6) == (caliber > 6) }
        let cell = family[((variant % family.count) + family.count) % family.count]
        return (cell, caliber / cell.caliber)
    }

    /// The atlas cell a hole is stamped from, and the square it covers on the card (mm):
    /// everything the hole changes lies inside it.
    func stamp(for hole: BoardHole) -> (cell: Cell, rect: CGRect) {
        let (cell, scale) = cell(caliber: hole.caliber, variant: hole.variant)
        let side = cellSize * scale
        return (cell, CGRect(x: hole.centre.x - side / 2, y: hole.centre.y - side / 2, width: side, height: side))
    }
}

/// The parts of `manifest.json` the app reads.
private struct Manifest: Decodable {
    struct File: Decodable {
        var file: String
        var tileMM: Double?
    }

    struct Atlas: Decodable {
        struct Cell: Decodable {
            var caliber: Double
            var rectPixels: [Double]
            var variant: Int
        }

        var albedo: String
        var opening: String
        var normal: String
        var cellMM: Double
        var cells: [Cell]
    }

    struct Maps: Decodable {
        var albedo: String
        var normal: String
        var roughness: String
        var colour: String
    }

    struct Backer: Decodable {
        var albedo: String
        var normal: String
        var roughness: String
        var colourThroughHole: String
        var shadeUnderWall: String
    }

    struct Environment: Decodable {
        var file: String
    }

    var files: [File]
    var holeAtlas: Atlas
    var paper: [String: Maps]
    var backer: Backer
    var environment: Environment
}
