// When a photo was taken, from its EXIF, so a series read from an old photo is dated the
// day it was shot and Analys sees the real progress.

import Foundation
import ImageIO

/// The moment a photo was taken: EXIF DateTimeOriginal with its OffsetTimeOriginal, or, when
/// the camera wrote no offset, read in `timeZone`; then the digitised time, then the TIFF
/// time. Nil when the photo says nothing (a screenshot, a stripped file).
public func photoDate(_ data: Data, timeZone: TimeZone = .current) -> Date? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    else { return nil }
    let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
    let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
    let candidates: [(time: CFString, offset: CFString?, in: [CFString: Any])] = [
        (kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifOffsetTimeOriginal, exif),
        (kCGImagePropertyExifDateTimeDigitized, kCGImagePropertyExifOffsetTimeDigitized, exif),
        (kCGImagePropertyTIFFDateTime, kCGImagePropertyExifOffsetTime, tiff),
    ]
    for candidate in candidates {
        guard let text = candidate.in[candidate.time] as? String else { continue }
        let offset = candidate.offset.flatMap { exif[$0] as? String }
        if let date = exifDate(text, offset: offset, timeZone: timeZone) { return date }
    }
    return nil
}

/// "2026:10:12 14:03:51" with an offset such as "+02:00", or in `timeZone` without one.
func exifDate(_ text: String, offset: String?, timeZone: TimeZone) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    if let offset, !offset.isEmpty {
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
        if let date = formatter.date(from: text + offset) { return date }
    }
    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    formatter.timeZone = timeZone
    return formatter.date(from: text)
}
