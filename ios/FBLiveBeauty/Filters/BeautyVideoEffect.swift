import CoreImage
import CoreMedia
import Foundation
import HaishinKit
import os

/// Real-time GPU beauty and color-grading VideoEffect for HaishinKit RTMPStream.
/// - When Tencent Beauty AR (`TencentBeautyEngine.shared`) is licensed and active, converts camera
///   frames to pooled `32BGRA`, processes them through Tencent's 3D AI beauty engine (`TEBeautyKit`),
///   then applies TikTok-parity shadow/midtone lift, porcelain-rosy white balance, luminance sharpening
///   (zero double-smoothing), and SDR `[0.0, 1.0]` clamping.
/// - When Tencent license is not yet configured, gracefully falls back to the built-in 9-tap
///   Metal skin-smoothing + whitening + lighting filter.
public final class BeautyVideoEffect: VideoEffect {
    private let settingsLock: OSAllocatedUnfairLock<BeautySettings>

    /// Compiled once from `default.metallib`; nil if the Metal library is unavailable.
    private static let skinSmoothingKernel: CIKernel? = {
        guard let url = Bundle.main.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? CIKernel(functionName: "skinSmoothingKernel", fromMetalLibraryData: data)
    }()

    private static let sdrMinVector = CIVector(x: 0.0, y: 0.0, z: 0.0, w: 0.0)
    private static let sdrMaxVector = CIVector(x: 1.0, y: 1.0, z: 1.0, w: 1.0)
    private static let targetNeutral6500 = CIVector(x: 6500.0, y: 0.0)
    private static let fallbackTonePoint0 = CIVector(x: 0.0, y: 0.0)
    private static let fallbackTonePoint1 = CIVector(x: 0.25, y: 0.29)
    private static let fallbackTonePoint2 = CIVector(x: 0.50, y: 0.55)
    private static let fallbackTonePoint3 = CIVector(x: 0.75, y: 0.79)
    private static let fallbackTonePoint4 = CIVector(x: 1.0, y: 1.0)

    /// Thread-safe beauty settings snapshot read on the video processing queue and updated from the UI.
    public var settings: BeautySettings {
        get {
            settingsLock.withLock { $0 }
        }
        set {
            let clamped = newValue.clamped
            settingsLock.withLock { $0 = clamped }
        }
    }

    public init(settings: BeautySettings = .brightClear) {
        self.settingsLock = OSAllocatedUnfairLock(initialState: settings.clamped)
        super.init()
    }

    public override func execute(_ image: CIImage, info: CMSampleBuffer?) -> CIImage {
        let current = settings
        let tencentEngine = TencentBeautyEngine.shared
        var usedTencentAR = false
        var output = image

        // 0. Tencent Beauty AR (TikTok-grade 3D beauty, face shaping, natural makeup) via pooled 32BGRA.
        if tencentEngine.isActiveForProcessing,
           let processed = tencentEngine.processCIImage(image, sampleBuffer: info) {
            output = processed
            usedTencentAR = true
        }

        // Fast bypass when neither Tencent AR nor lighting/Metal adjustments are active.
        if !usedTencentAR && current.isIdentity {
            return image
        }

        let originalExtent = output.extent

        // 1. Moderate shadow/midtone lift ONLY on unlicensed fallback path.
        // When Tencent Beauty AR is active, it already whitens/brightens skin on the face without blowing out highlights.
        if !usedTencentAR && !current.isIdentity {
            output = output
                .applyingFilter(
                    "CIHighlightShadowAdjust",
                    parameters: [
                        "inputShadowAmount": NSNumber(value: 0.20),
                        "inputHighlightAmount": NSNumber(value: 0.95)
                    ]
                )
                .applyingFilter(
                    "CIToneCurve",
                    parameters: [
                        "inputPoint0": Self.fallbackTonePoint0,
                        "inputPoint1": Self.fallbackTonePoint1,
                        "inputPoint2": Self.fallbackTonePoint2,
                        "inputPoint3": Self.fallbackTonePoint3,
                        "inputPoint4": Self.fallbackTonePoint4
                    ]
                )
        }

        // 2. Exposure lift (gentle when Tencent AR is active so highlights never clip to white)
        let effectiveEV = usedTencentAR ? (current.exposure * 0.30) : current.exposure
        if abs(effectiveEV) > 0.001 {
            output = output.applyingFilter(
                "CIExposureAdjust",
                parameters: [
                    kCIInputEVKey: NSNumber(value: effectiveEV)
                ]
            )
        }

        // 3. Gentle cool-pastel white balance (Khử ám vàng nhẹ nhàng, không bệt màu)
        if abs(current.warmth) > 0.001 {
            let tempScale: Float = usedTencentAR ? 350.0 : 900.0
            let sourceTemp = CGFloat(6500.0 + current.warmth * tempScale)
            let sourceTint: CGFloat = (usedTencentAR || current.warmth >= 0) ? 0.0 : CGFloat(current.warmth * 14.0)
            output = output.applyingFilter(
                "CITemperatureAndTint",
                parameters: [
                    "inputNeutral": CIVector(x: sourceTemp, y: sourceTint),
                    "inputTargetNeutral": Self.targetNeutral6500
                ]
            )
        }

        // 4. Clarity / contrast (Trong trẻo)
        let (aiClarity, aiSharpen) = usedTencentAR ? tencentEngine.currentClarityAndSharpen : (0, 0)
        let clarityContrastBoost: Float = usedTencentAR ? (aiClarity / 100.0) * 0.06 : 0.0
        let totalContrast = min(max(current.contrast + clarityContrastBoost, 0.8), 1.35)
        if abs(totalContrast - 1.0) > 0.001 {
            output = output.applyingFilter(
                "CIColorControls",
                parameters: [
                    kCIInputContrastKey: NSNumber(value: totalContrast)
                ]
            )
        }

        // 5. Natural color vibrance (Tươi màu)
        if abs(current.vibrance) > 0.001 {
            output = output.applyingFilter(
                "CIVibrance",
                parameters: [
                    "inputAmount": NSNumber(value: current.vibrance)
                ]
            )
        }

        // 6. Post-processing:
        // - Tencent AR active: light edge sharpening (max 0.28, radius 0.7) so eyes/products stay crisp without sharpening ISO grain.
        // - Tencent AR inactive: fall back to 9-tap Metal skin smoothing & whitening kernel.
        if usedTencentAR {
            let sharpenAmount = min(0.28, Double(aiSharpen / 100.0) * 0.22 + Double(aiClarity / 100.0) * 0.06)
            if sharpenAmount > 0.01 {
                output = output
                    .clampedToExtent()
                    .applyingFilter(
                        "CISharpenLuminance",
                        parameters: [
                            kCIInputSharpnessKey: NSNumber(value: sharpenAmount),
                            kCIInputRadiusKey: NSNumber(value: 0.7)
                        ]
                    )
                    .cropped(to: originalExtent)
            }
        } else {
            output = applyBeautyKernel(
                to: output,
                extent: originalExtent,
                smoothStrength: current.skinSmooth,
                whitenStrength: current.skinWhiten
            )
        }

        // 7. Strict SDR [0.0, 1.0] clamp so iPhone EDR/HDR values don't get crushed by H.264 8-bit encoder.
        return output.applyingFilter(
            "CIColorClamp",
            parameters: [
                "inputMinComponents": Self.sdrMinVector,
                "inputMaxComponents": Self.sdrMaxVector
            ]
        )
    }

    private func applyBeautyKernel(
        to image: CIImage,
        extent: CGRect,
        smoothStrength: Float,
        whitenStrength: Float
    ) -> CIImage {
        let shadowLift: Float = 0.09

        if let kernel = Self.skinSmoothingKernel {
            let radius: Float = 1.4 + smoothStrength * 2.1
            let roiMargin = smoothStrength > 0.001 ? CGFloat(ceil(radius + 1.0)) : 0.0
            let inputImage = smoothStrength > 0.001 ? image.clampedToExtent() : image

            if let processed = kernel.apply(
                extent: extent,
                roiCallback: { _, rect in
                    roiMargin > 0.0 ? rect.insetBy(dx: -roiMargin, dy: -roiMargin) : rect
                },
                arguments: [
                    inputImage,
                    NSNumber(value: smoothStrength),
                    NSNumber(value: whitenStrength),
                    NSNumber(value: radius),
                    NSNumber(value: shadowLift)
                ]
            ) {
                return processed
            }
        }

        // Graceful CoreImage fallback if the Metal CIKernel library is unavailable.
        var fallback = image
        if smoothStrength > 0.001 {
            let noiseLevel = 0.02 + Double(smoothStrength) * 0.045
            let sharpness = max(0.25, 0.50 - Double(smoothStrength) * 0.15)
            fallback = fallback
                .clampedToExtent()
                .applyingFilter(
                    "CINoiseReduction",
                    parameters: [
                        "inputNoiseLevel": NSNumber(value: noiseLevel),
                        "inputSharpness": NSNumber(value: sharpness)
                    ]
                )
                .cropped(to: extent)
        }

        return fallback
    }
}
