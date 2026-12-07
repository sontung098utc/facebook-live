import Foundation

/// Natural lipstick shade presets with Vietnamese display names and normalized sRGB values.
public enum LipColor: String, CaseIterable, Identifiable, Codable, Sendable {
    case rosePink
    case coralRed
    case rubyRed
    case dustyRose

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rosePink:
            return "Hồng baby"
        case .coralRed:
            return "Đỏ cam"
        case .rubyRed:
            return "Đỏ ruby"
        case .dustyRose:
            return "Hồng đất"
        }
    }

    /// Normalized sRGB color components in 0.0...1.0.
    public var rgb: (r: Float, g: Float, b: Float) {
        switch self {
        case .rosePink:
            return (r: 0.92, g: 0.44, b: 0.54)
        case .coralRed:
            return (r: 0.90, g: 0.28, b: 0.20)
        case .rubyRed:
            return (r: 0.78, g: 0.12, b: 0.22)
        case .dustyRose:
            return (r: 0.72, g: 0.38, b: 0.42)
        }
    }
}

/// Configurable real-time beauty, skin whitening, lipstick, and color grading parameters for Facebook Live streaming.
public struct BeautySettings: Codable, Equatable, Sendable {
    public static let exposureRange: ClosedRange<Float> = -1.0...1.5
    public static let warmthRange: ClosedRange<Float> = -1.0...1.0
    public static let contrastRange: ClosedRange<Float> = 0.8...1.4
    public static let vibranceRange: ClosedRange<Float> = -0.5...1.0
    public static let skinSmoothRange: ClosedRange<Float> = 0.0...1.0
    public static let skinWhitenRange: ClosedRange<Float> = 0.0...1.0
    public static let lipTintRange: ClosedRange<Float> = 0.0...1.0

    /// Exposure adjustment in EV (-1.0...1.5, default 0.25).
    public var exposure: Float
    /// White balance warmth (-1.0...1.0, default 0.0; negative = cooler/whiter to remove yellow dullness, positive = warmer).
    public var warmth: Float
    /// Contrast multiplier (0.8...1.4, default 1.06).
    public var contrast: Float
    /// Vibrance adjustment (-0.5...1.0, default 0.15).
    public var vibrance: Float
    /// Edge-preserving natural skin smoothing strength (0.0...1.0, default 0.45).
    public var skinSmooth: Float
    /// Skin-masked natural whitening strength (0.0...1.0, default 0.35).
    public var skinWhiten: Float
    /// Vision-tracked natural lipstick opacity (0.0...1.0, default 0.25).
    public var lipTint: Float
    /// Selected lipstick shade (default `.coralRed`).
    public var lipColor: LipColor

    public init(
        exposure: Float = 0.25,
        warmth: Float = 0.0,
        contrast: Float = 1.06,
        vibrance: Float = 0.15,
        skinSmooth: Float = 0.45,
        skinWhiten: Float = 0.35,
        lipTint: Float = 0.25,
        lipColor: LipColor = .coralRed
    ) {
        self.exposure = exposure
        self.warmth = warmth
        self.contrast = contrast
        self.vibrance = vibrance
        self.skinSmooth = skinSmooth
        self.skinWhiten = skinWhiten
        self.lipTint = lipTint
        self.lipColor = lipColor
    }

    private enum CodingKeys: String, CodingKey {
        case exposure
        case warmth
        case contrast
        case vibrance
        case skinSmooth
        case skinWhiten
        case lipTint
        case lipColor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.exposure = try container.decodeIfPresent(Float.self, forKey: .exposure) ?? 0.25
        self.warmth = try container.decodeIfPresent(Float.self, forKey: .warmth) ?? 0.0
        self.contrast = try container.decodeIfPresent(Float.self, forKey: .contrast) ?? 1.06
        self.vibrance = try container.decodeIfPresent(Float.self, forKey: .vibrance) ?? 0.15
        self.skinSmooth = try container.decodeIfPresent(Float.self, forKey: .skinSmooth) ?? 0.45
        self.skinWhiten = try container.decodeIfPresent(Float.self, forKey: .skinWhiten) ?? 0.35
        self.lipTint = try container.decodeIfPresent(Float.self, forKey: .lipTint) ?? 0.25
        self.lipColor = try container.decodeIfPresent(LipColor.self, forKey: .lipColor) ?? .coralRed
    }

    /// Returns a copy with all parameters clamped to their valid ranges.
    public var clamped: BeautySettings {
        BeautySettings(
            exposure: min(max(exposure, Self.exposureRange.lowerBound), Self.exposureRange.upperBound),
            warmth: min(max(warmth, Self.warmthRange.lowerBound), Self.warmthRange.upperBound),
            contrast: min(max(contrast, Self.contrastRange.lowerBound), Self.contrastRange.upperBound),
            vibrance: min(max(vibrance, Self.vibranceRange.lowerBound), Self.vibranceRange.upperBound),
            skinSmooth: min(max(skinSmooth, Self.skinSmoothRange.lowerBound), Self.skinSmoothRange.upperBound),
            skinWhiten: min(max(skinWhiten, Self.skinWhitenRange.lowerBound), Self.skinWhitenRange.upperBound),
            lipTint: min(max(lipTint, Self.lipTintRange.lowerBound), Self.lipTintRange.upperBound),
            lipColor: lipColor
        )
    }

    /// Returns `true` when all parameters are neutral and the filter chain can be bypassed.
    public var isIdentity: Bool {
        let epsilon: Float = 0.0005
        return abs(exposure) < epsilon
            && abs(warmth) < epsilon
            && abs(contrast - 1.0) < epsilon
            && abs(vibrance) < epsilon
            && skinSmooth < epsilon
            && skinWhiten < epsilon
            && lipTint < epsilon
    }

    // MARK: - Presets

    /// Gốc: No adjustments, true camera passthrough.
    public static let original = BeautySettings(
        exposure: 0.0,
        warmth: 0.0,
        contrast: 1.0,
        vibrance: 0.0,
        skinSmooth: 0.0,
        skinWhiten: 0.0,
        lipTint: 0.0,
        lipColor: .coralRed
    )

    /// Tự nhiên: Clean brightening, subtle whitening, light dusty-rose lip tint, crisp detail.
    public static let natural = BeautySettings(
        exposure: 0.22,
        warmth: -0.06,
        contrast: 1.05,
        vibrance: 0.14,
        skinSmooth: 0.28,
        skinWhiten: 0.22,
        lipTint: 0.18,
        lipColor: .dustyRose
    )

    /// Sáng trong: Bright, rosy-white, crisp look tuned to stay vivid on Facebook Live H.264.
    public static let brightClear = BeautySettings(
        exposure: 0.32,
        warmth: -0.10,
        contrast: 1.08,
        vibrance: 0.20,
        skinSmooth: 0.42,
        skinWhiten: 0.38,
        lipTint: 0.28,
        lipColor: .coralRed
    )

    /// Hàn Quốc: Bright milky-rosy skin with silky smoothing and baby-pink lip tint.
    public static let korean = BeautySettings(
        exposure: 0.45,
        warmth: -0.18,
        contrast: 1.06,
        vibrance: 0.22,
        skinSmooth: 0.56,
        skinWhiten: 0.55,
        lipTint: 0.35,
        lipColor: .rosePink
    )

    /// Cứu sáng yếu: Strong dim-room lift, yellow-cast removal, clear whitening, ruby lip pop.
    public static let lowLightRescue = BeautySettings(
        exposure: 0.78,
        warmth: -0.12,
        contrast: 1.12,
        vibrance: 0.24,
        skinSmooth: 0.45,
        skinWhiten: 0.42,
        lipTint: 0.30,
        lipColor: .rubyRed
    )
}

/// Built-in 1-tap beauty presets with Vietnamese display labels.
public enum BeautyPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case original
    case natural
    case brightClear
    case korean
    case lowLightRescue

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original:
            return "Gốc"
        case .natural:
            return "Tự nhiên"
        case .brightClear:
            return "Sáng trong"
        case .korean:
            return "Hàn Quốc"
        case .lowLightRescue:
            return "Cứu sáng yếu"
        }
    }

    public var settings: BeautySettings {
        switch self {
        case .original:
            return .original
        case .natural:
            return .natural
        case .brightClear:
            return .brightClear
        case .korean:
            return .korean
        case .lowLightRescue:
            return .lowLightRescue
        }
    }
}
