// When a photo was taken: its EXIF time with the camera's offset, in the phone's time zone
// without one, and nothing for a photo that says nothing.

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TraffbildCore

/// A small JPEG with these EXIF fields.
func jpeg(exif: [CFString: Any]) throws -> Data {
    let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(gray: 0.5, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), [kCGImagePropertyExifDictionary: exif] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

@Suite("When a photo was taken")
struct PhotoDateTests {
    @Test("the EXIF time with the camera's offset is that moment anywhere")
    func withOffset() throws {
        let data = try jpeg(exif: [kCGImagePropertyExifDateTimeOriginal: "2026:10:12 14:03:51", kCGImagePropertyExifOffsetTimeOriginal: "+02:00"])
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        #expect(photoDate(data, timeZone: newYork) == Date(timeIntervalSince1970: 1_791_806_631))  // 2026-10-12 12:03:51 UTC
    }

    @Test("without an offset the time is read in the phone's time zone")
    func withoutOffset() throws {
        let data = try jpeg(exif: [kCGImagePropertyExifDateTimeOriginal: "2026:10:12 14:03:51"])
        let utc = try #require(TimeZone(identifier: "UTC")), stockholm = try #require(TimeZone(identifier: "Europe/Stockholm"))
        #expect(photoDate(data, timeZone: utc) == Date(timeIntervalSince1970: 1_791_813_831))
        // Summer time in Stockholm until 25 October: two hours ahead.
        #expect(photoDate(data, timeZone: stockholm) == Date(timeIntervalSince1970: 1_791_806_631))
    }

    @Test("a photo with no time, or one that can't be read, has no date")
    func none() throws {
        #expect(photoDate(try jpeg(exif: [kCGImagePropertyExifExposureTime: 0.01])) == nil)
        #expect(photoDate(Data("not a photo".utf8)) == nil)
        #expect(exifDate("2026-10-12 14:03:51", offset: nil, timeZone: .current) == nil)
    }
}
