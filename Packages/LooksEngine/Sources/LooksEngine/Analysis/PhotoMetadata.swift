import Foundation
import ImageIO

/// 分析需要的 EXIF。每一項都可為空。
public struct PhotoMetadata: Sendable, Equatable {
    public var captureDate: Date?
    public var iso: Double?
    public var exposureTime: Double?
    public var brightnessValue: Double?

    public init(captureDate: Date? = nil, iso: Double? = nil,
                exposureTime: Double? = nil, brightnessValue: Double? = nil) {
        self.captureDate = captureDate
        self.iso = iso
        self.exposureTime = exposureTime
        self.brightnessValue = brightnessValue
    }

    public var isEmpty: Bool {
        captureDate == nil && iso == nil && exposureTime == nil && brightnessValue == nil
    }

    public static func read(from url: URL) -> PhotoMetadata {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        else { return PhotoMetadata() }
        var meta = PhotoMetadata()
        if let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            meta.captureDate = formatter.date(from: text)
        }
        meta.iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.doubleValue
        meta.exposureTime = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
        meta.brightnessValue = (exif[kCGImagePropertyExifBrightnessValue] as? NSNumber)?.doubleValue
        return meta
    }
}
