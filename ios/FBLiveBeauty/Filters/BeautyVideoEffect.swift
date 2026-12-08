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
    private static let tonePoint0 = CIVector(x: 0.0, y: 0.0)
    private static let tonePoint1 = CIVector(x: 0.25, y: 0.34)
    private static let tonePoint2 = CIVector(x: 0.50, y: 0.61)
    private static let tonePoint3 = CIVector(x: 0.75, y: 0.83)
    private static let tonePoint4 = CIVector(x: 1.0, y: 1.0)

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

        // 1. Natural shadow & midtone lift (matches TikTok Live's bright indoor look without blowing out highlights).
        if !current.isIdentity || usedTencentAR {
            output = output
                .applyingFilter(
                    "CIHighlightShadowAdjust",
                    parameters: [
                        "inputShadowAmount": NSNumber(value: 0.42),
                        "inputHighlightAmount": NSNumber(value: 0.90)
                    ]
                )
                .applyingFilter(
                    "CIToneCurve",
                    parameters: [
                        "inputPoint0": Self.tonePoint0,
                        "inputPoint1": Self.tonePoint1,
                        "inputPoint2": Self.tonePoint2,
                        "inputPoint3": Self.tonePoint3,
                        "inputPoint4": Self.tonePoint4
                    ]
                )
        }

        // 2. Exposure lift (Độ sáng)
        if abs(current.exposure) > 0.001 {
            output = output.applyingFilter(
                "CIExposureAdjust",
                parameters: [
                    kCIInputEVKey: NSNumber(value: current.exposure)
                ]
            )
        }

        // 3. White balance / cool-rosy pastel tone (Khử ám vàng nâu, trắng hồng trong trẻo)
        if abs(current.warmth) > 0.001 {
            let sourceTemp = CGFloat(6500.0 + current.warmth * 1350.0)
            // Slight negative source tint when cooling gently shifts indoor yellow-green toward clean rosy pastel.
            let sourceTint: CGFloat = current.warmth < 0 ? CGFloat(current.warmth * 26.0) : 0.0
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
        let clarityContrastBoost: Float = usedTencentAR ? (aiClarity / 100.0) * 0.12 : 0.0
        let totalContrast = min(max(current.contrast + clarityContrastBoost, 0.8), 1.45)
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
        // - Tencent AR active: NEVER double-smooth; apply crisp luminance sharpening for razor-sharp eyes/products.
        // - Tencent AR inactive: fall back to 9-tap Metal skin smoothing & whitening kernel.
        if usedTencentAR {
            let sharpenAmount = Double(aiSharpen / 100.0) * 0.60 + Double(aiClarity / 100.0) * 0.25
            if sharpenAmount > 0.01 {
                output = output
                    .clampedToExtent()
                    .applyingFilter(
                        "CISharpenLuminance",
                        parameters: [
                            kCIInputSharpnessKey: NSNumber(value: sharpenAmount),
                            kCIInputRadiusKey: NSNumber(value: 1.1)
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
