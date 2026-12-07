import CoreImage
import CoreMedia
import Foundation
import HaishinKit
import os

/// Real-time GPU beauty, skin whitening, natural lipstick, and color-grading VideoEffect for HaishinKit RTMPStream.
/// Uses lazy CoreImage filter graphs, a once-loaded 9-tap Metal CIKernel, and an async throttled Vision lip processor
/// with zero per-frame CIKernel/CIContext allocations for smooth multi-hour Facebook Live streaming.
public final class BeautyVideoEffect: VideoEffect {
    private let settingsLock: OSAllocatedUnfairLock<BeautySettings>
    private let lipTintProcessor = LipTintProcessor()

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
        if current.isIdentity {
            return image
        }

        let originalExtent = image.extent
        var output = image

        // 1. Exposure lift (Độ sáng)
        if abs(current.exposure) > 0.001 {
            output = output.applyingFilter(
                "CIExposureAdjust",
                parameters: [
                    kCIInputEVKey: NSNumber(value: current.exposure)
                ]
            )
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
        if abs(current.contrast - 1.0) > 0.001 {
            output = output.applyingFilter(
                "CIColorControls",
                parameters: [
                    kCIInputContrastKey: NSNumber(value: current.contrast)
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

        // 5. Fast 9-tap Metal skin smoothing + crisp sharpening + skin whitening + shadow lift
        output = applyBeautyKernel(
            to: output,
            extent: originalExtent,
            smoothStrength: current.skinSmooth,
            whitenStrength: current.skinWhiten
        )

        // 6. Natural Vision-tracked lipstick (non-blocking ~12Hz async landmark tracking on raw camera frame)
        if current.lipTint > 0.001 {
            lipTintProcessor.submitFrameIfReady(image: image)
            if let lipMask = lipTintProcessor.currentLipMask(for: originalExtent) {
                output = applyLipTint(
                    to: output,
                    mask: lipMask,
                    extent: originalExtent,
                    color: current.lipColor,
                    strength: current.lipTint
                )
            }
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

    private func applyLipTint(
        to image: CIImage,
        mask: CIImage,
        extent: CGRect,
        color: LipColor,
        strength: Float
    ) -> CIImage {
        let rgb = color.rgb
        let lipSolid = CIImage(
            color: CIColor(
                red: CGFloat(rgb.r),
                green: CGFloat(rgb.g),
                blue: CGFloat(rgb.b),
                alpha: 1.0
            )
        ).cropped(to: extent)

        // SoftLight preserves natural lip highlights, gloss, and fine texture while tinting.
        let tinted = lipSolid.applyingFilter(
            "CISoftLightBlendMode",
            parameters: [kCIInputBackgroundImageKey: image]
        )

        let opacity = CGFloat(min(max(strength, 0.0), 1.0) * 0.85)
        let scaledMask = mask.applyingFilter(
            "CIColorMatrix",
            parameters: [
                "inputRVector": CIVector(x: opacity, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: opacity, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: opacity, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ]
        )

        return tinted.applyingFilter(
            "CIBlendWithMask",
            parameters: [
                kCIInputBackgroundImageKey: image,
                kCIInputMaskImageKey: scaledMask
            ]
        )
    }
}
