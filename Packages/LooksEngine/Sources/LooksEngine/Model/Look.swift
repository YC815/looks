import Foundation

public struct CurvePoint: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct BasicAdjustments: Codable, Sendable, Equatable {
    public var exposure = 0.0
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    public var temperature = 0.0
    public var tint = 0.0
    public var vibrance = 0.0
    public var saturation = 0.0
    public init() {}
}

/// 空陣列代表直線。
public struct Curves: Codable, Sendable, Equatable {
    public var luma: [CurvePoint] = []
    public var red: [CurvePoint] = []
    public var green: [CurvePoint] = []
    public var blue: [CurvePoint] = []
    public init() {}
}

public struct BandAdjustment: Codable, Sendable, Equatable {
    public var hue = 0.0
    public var saturation = 0.0
    public var luminance = 0.0
    public init() {}
}

public struct ColorMixer: Codable, Sendable, Equatable {
    public var red = BandAdjustment()
    public var orange = BandAdjustment()
    public var yellow = BandAdjustment()
    public var green = BandAdjustment()
    public var aqua = BandAdjustment()
    public var blue = BandAdjustment()
    public var purple = BandAdjustment()
    public var magenta = BandAdjustment()
    public init() {}
}

public struct GradingWheel: Codable, Sendable, Equatable {
    /// 0...360
    public var hue = 0.0
    /// 0...1
    public var amount = 0.0
    /// -1...1
    public var luminance = 0.0
    public init() {}
}

public struct ColorGrading: Codable, Sendable, Equatable {
    public var shadows = GradingWheel()
    public var midtones = GradingWheel()
    public var highlights = GradingWheel()
    public var balance = 0.0
    public init() {}
}

public struct Texture: Codable, Sendable, Equatable {
    public var grain = 0.0
    public var vignette = 0.0
    public var clarity = 0.0
    public var dehaze = 0.0
    public init() {}
}

public enum MaskKind: String, Codable, Sendable, Equatable {
    case subject, background, sky, linear, radial
}

public struct MaskAdjustment: Codable, Sendable, Equatable {
    public var kind: MaskKind
    /// 線性／放射遮罩的幾何參數（正規化座標 0...1）。
    public var centerX = 0.5
    public var centerY = 0.5
    public var radiusX = 0.5
    public var radiusY = 0.5
    public var angle = 0.0
    public var feather = 0.5
    public var exposure = 0.0
    public var contrast = 0.0
    public var saturation = 0.0
    public var temperature = 0.0
    public init(kind: MaskKind) { self.kind = kind }
}

public struct Look: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var basic = BasicAdjustments()
    public var curves = Curves()
    public var mixer = ColorMixer()
    public var grading = ColorGrading()
    public var texture = Texture()
    public var masks: [MaskAdjustment] = []
    public var baseLUT: CubeLUT?

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }

    public static var neutral: Look { Look(name: "中性") }
}

public struct LookApplication: Codable, Sendable, Equatable {
    /// 0...1
    public var strength = 1.0
    /// -1...1
    public var warmth = 0.0
    /// -1...1
    public var brightness = 0.0
    public init(strength: Double = 1, warmth: Double = 0, brightness: Double = 0) {
        self.strength = strength
        self.warmth = warmth
        self.brightness = brightness
    }
}
