import CoreImage
import CoreMedia
import Foundation
import HaishinKit
import os

/// Real-time GPU beauty and color-grading VideoEffect for HaishinKit RTMPStream.
/// Uses lazy CoreImage filter graphs and a once-loaded Metal CIKernel with zero per-frame
/// allocations of CIKernel or CIContext to sustain multi-hour live streams without memory leaks.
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
        // Lowering inputNeutral temperature relative to 6500K cools the image and clears yellow cast.
        if abs(current.warmth) > 0.001 {
            let sourceTemp = CGFloat(6500.0 + current.warmth * 1200.0)
            output = output.applyingFilter(
                "CITemperatureAndTint",
                parameters: [
                    "inputNeutral": CIVector(x: sourceTemp, y: 0.0),
                    "inputTargetNeutral": CIVector(x: 6500.0, y: 0.0)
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

        // 5. Edge-preserving skin smoothing (Mịn da tự nhiên)
        if current.skinSmooth > 0.001 {
            output = applySkinSmoothing(to: output, extent: originalExtent, strength: current.skinSmooth)
        }

        return output
    }

    private func applySkinSmoothing(to image: CIImage, extent: CGRect, strength: Float) -> CIImage {
        if let kernel = Self.skinSmoothingKernel {
            let radius: Float = 2.0 + strength * 3.5
            let roiMargin = CGFloat(ceil(radius + 1.0))
            let clampedInput = image.clampedToExtent()

            if let smoothed = kernel.apply(
                extent: extent,
                roiCallback: { _, rect in
                    rect.insetBy(dx: -roiMargin, dy: -roiMargin)
                },
                arguments: [
                    clampedInput,
                    NSNumber(value: strength),
                    NSNumber(value: radius)
                ]
            ) {
                return smoothed
            }
        }

        // Graceful CoreImage fallback if the Metal CIKernel library is unavailable.
        let noiseLevel = 0.02 + Double(strength) * 0.055
        let sharpness = max(0.15, 0.45 - Double(strength) * 0.20)
        return image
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
}
