import CoreImage
import CoreMedia
import Foundation
import HaishinKit
import os

/// Real-time GPU beauty and color-grading VideoEffect for HaishinKit RTMPStream.
/// - When Tencent Beauty AR (`TencentBeautyEngine.shared`) is licensed and active, routes camera
///   `CVPixelBuffer` frames through Tencent's 3D AI beauty engine (`TEBeautyKit` / `XMagic`) at full
///   native render resolution, then applies clarity/luminance sharpening (eliminating haziness),
///   optional lighting/color grading, and SDR `[0.0, 1.0]` clamping (ZERO double-smoothing).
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

        // 0. Tencent Beauty AR (TikTok-grade 3D beauty, face shaping, natural makeup) when active.
        if tencentEngine.isActiveForProcessing,
           let sampleBuffer = info,
           let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
           let processedBuffer = tencentEngine.processPixelBuffer(pixelBuffer) {
            var processedImage = CIImage(cvPixelBuffer: processedBuffer)
            let targetExtent = image.extent
            let srcExtent = processedImage.extent
            if srcExtent.width > 0, srcExtent.height > 0,
               (abs(srcExtent.width - targetExtent.width) > 0.5 || abs(srcExtent.height - targetExtent.height) > 0.5) {
                let scaleX = targetExtent.width / srcExtent.width
                let scaleY = targetExtent.height / srcExtent.height
                processedImage = processedImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            }
            if abs(processedImage.extent.origin.x - targetExtent.origin.x) > 0.5
                || abs(processedImage.extent.origin.y - targetExtent.origin.y) > 0.5 {
                let dx = targetExtent.origin.x - processedImage.extent.origin.x
                let dy = targetExtent.origin.y - processedImage.extent.origin.y
                processedImage = processedImage.transformed(by: CGAffineTransform(translationX: dx, y: dy))
            }
            output = processedImage
            usedTencentAR = true
        }

        // Fast bypass when neither Tencent AR nor lighting/Metal adjustments are active.
        if !usedTencentAR && current.isIdentity {
            return image
        }

        let originalExtent = output.extent

        // 1. Exposure lift (Độ sáng)
        if abs(current.exposure) > 0.001 {
            // Keep exposure gentle when Tencent whitening is active so whites never look milky/hazy.
            let effectiveEV = usedTencentAR ? (current.exposure * 0.65) : current.exposure
            if abs(effectiveEV) > 0.001 {
                output = output.applyingFilter(
                    "CIExposureAdjust",
                    parameters: [
                        kCIInputEVKey: NSNumber(value: effectiveEV)
                    ]
                )
            }
        }

        // 2. White balance / yellow dullness removal (Khử ám vàng / xỉn màu)
        if abs(current.warmth) > 0.001 {
            let sourceTemp = CGFloat(6500.0 + current.warmth * 1200.0)
            output = output.applyingFilter(
                "CITemperatureAndTint",
                parameters: [
                    "inputNeutral": CIVector(x: sourceTemp, y: 0.0),
                    "inputTargetNeutral": Self.targetNeutral6500
                ]
            )
        }

        // 3. Clarity / contrast (Trong trẻo)
        let (aiClarity, aiSharpen) = usedTencentAR ? tencentEngine.currentClarityAndSharpen : (0, 0)
        let clarityContrastBoost: Float = usedTencentAR ? (aiClarity / 100.0) * 0.12 : 0.0
        let totalContrast = min(max(current.contrast + clarityContrastBoost, 0.8), 1.5)
        if abs(totalContrast - 1.0) > 0.001 {
            output = output.applyingFilter(
                "CIColorControls",
                parameters: [
                    kCIInputContrastKey: NSNumber(value: totalContrast)
                ]
            )
        }

        // 4. Natural color vibrance (Tươi màu)
        if abs(current.vibrance) > 0.001 {
            output = output.applyingFilter(
                "CIVibrance",
                parameters: [
                    "inputAmount": NSNumber(value: current.vibrance)
                ]
            )
        }

        // 5. Post-processing:
        // - Tencent AR active: NEVER double-smooth; apply crisp luminance sharpening to keep eyes/hair/products sharp.
        // - Tencent AR inactive: fall back to 9-tap Metal skin smoothing & whitening kernel.
        if usedTencentAR {
            let sharpenAmount = Double(aiSharpen / 100.0) * 0.55 + Double(aiClarity / 100.0) * 0.25
            if sharpenAmount > 0.01 {
                output = output
                    .clampedToExtent()
                    .applyingFilter(
                        "CISharpenLuminance",
                        parameters: [
                            kCIInputSharpnessKey: NSNumber(value: sharpenAmount),
                            kCIInputRadiusKey: NSNumber(value: 1.2)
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

        // 6. Strict SDR [0.0, 1.0] clamp so iPhone EDR/HDR values don't get crushed by H.264 8-bit encoder.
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
        // Gentle shadow lift counters Facebook Live's darker Rec.709 H.264 transcoding.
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
        var fallback = image.applyingFilter(
            "CIHighlightShadowAdjust",
            parameters: [
                "inputShadowAmount": NSNumber(value: 0.16 + Double(whitenStrength) * 0.20),
                "inputHighlightAmount": NSNumber(value: 1.0)
            ]
        )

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
