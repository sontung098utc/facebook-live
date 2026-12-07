import Foundation

/// Configurable real-time beauty and color grading parameters for Facebook Live streaming.
public struct BeautySettings: Codable, Equatable, Sendable {
    public static let exposureRange: ClosedRange<Float> = -1.0...1.5
    public static let warmthRange: ClosedRange<Float> = -1.0...1.0
    public static let contrastRange: ClosedRange<Float> = 0.8...1.4
    public static let vibranceRange: ClosedRange<Float> = -0.5...1.0
    public static let skinSmoothRange: ClosedRange<Float> = 0.0...1.0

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

    public init(
        exposure: Float = 0.25,
        warmth: Float = 0.0,
        contrast: Float = 1.06,
        vibrance: Float = 0.15,
        skinSmooth: Float = 0.45
    ) {
        self.exposure = exposure
        self.warmth = warmth
        self.contrast = contrast
        self.vibrance = vibrance
        self.skinSmooth = skinSmooth
    }

    /// Returns a copy with all parameters clamped to their valid ranges.
    public var clamped: BeautySettings {
        BeautySettings(
            exposure: min(max(exposure, Self.exposureRange.lowerBound), Self.exposureRange.upperBound),
            warmth: min(max(warmth, Self.warmthRange.lowerBound), Self.warmthRange.upperBound),
            contrast: min(max(contrast, Self.contrastRange.lowerBound), Self.contrastRange.upperBound),
            vibrance: min(max(vibrance, Self.vibranceRange.lowerBound), Self.vibranceRange.upperBound),
            skinSmooth: min(max(skinSmooth, Self.skinSmoothRange.lowerBound), Self.skinSmoothRange.upperBound)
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
    }

    // MARK: - Presets

    /// Gốc: No adjustments, true camera passthrough.
    public static let original = BeautySettings(
        exposure: 0.0,
        warmth: 0.0,
        contrast: 1.0,
        vibrance: 0.0,
        skinSmooth: 0.0
    )

    /// Tự nhiên: Light brightening, gentle dullness removal, subtle skin polish.
    public static let natural = BeautySettings(
        exposure: 0.15,
        warmth: -0.05,
        contrast: 1.03,
        vibrance: 0.10,
        skinSmooth: 0.28
    )

    /// Sáng trong: Balanced bright, clear, crisp look ideal for live selling.
    public static let brightClear = BeautySettings(
        exposure: 0.25,
        warmth: -0.08,
        contrast: 1.06,
        vibrance: 0.15,
        skinSmooth: 0.45
    )

    /// Hàn Quốc: Bright, cool-milky tone with silky skin smoothing.
    public static let korean = BeautySettings(
        exposure: 0.38,
        warmth: -0.20,
        contrast: 1.02,
        vibrance: 0.18,
        skinSmooth: 0.65
    )

    /// Cứu sáng yếu: Lifts dim indoor lighting and clears yellow cast while keeping clarity.
    public static let lowLightRescue = BeautySettings(
        exposure: 0.70,
        warmth: -0.12,
        contrast: 1.10,
        vibrance: 0.20,
        skinSmooth: 0.50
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
