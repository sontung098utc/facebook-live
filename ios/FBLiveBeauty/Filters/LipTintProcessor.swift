import CoreGraphics
import CoreImage
import Foundation
import Vision
import os

/// Asynchronous, throttled Vision face-landmark processor that generates a soft-feathered
/// lip mask `CIImage` without ever blocking the 30fps video rendering pipeline.
public final class LipTintProcessor: @unchecked Sendable {
    private struct MaskState {
        var maskImage: CIImage?
        var extent: CGRect = .zero
        var timestamp: CFAbsoluteTime = 0
    }

    private struct DispatchState {
        var isProcessing: Bool = false
        var lastDispatchTime: CFAbsoluteTime = 0
    }

    private let visionQueue = DispatchQueue(
        label: "com.internal.fblivebeauty.liptint.vision",
        qos: .userInitiated
    )
    private let maskLock = OSAllocatedUnfairLock(initialState: MaskState())
    private let dispatchLock = OSAllocatedUnfairLock(initialState: DispatchState())

    /// Minimum interval between Vision detections (~11.7 Hz) to keep CPU/ANE load low.
    private let minInterval: CFTimeInterval = 0.085
    /// Cached lip mask expires after 0.5s if face leaves frame or detection stops.
    private let maskMaxAge: CFTimeInterval = 0.50

    private static let grayColorSpace = CGColorSpaceCreateDeviceGray()

    /// Reused strictly on `visionQueue` to avoid per-frame request allocations.
    private lazy var landmarksRequest: VNDetectFaceLandmarksRequest = {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = VNDetectFaceLandmarksRequestRevision3
        return request
    }()

    public init() {}

    /// Schedules asynchronous lip landmark detection if not busy and throttle interval has passed.
    /// Never blocks the caller.
    public func submitFrameIfReady(image: CIImage) {
        let now = CFAbsoluteTimeGetCurrent()
        let shouldDispatch: Bool = dispatchLock.withLock { state in
            guard !state.isProcessing, (now - state.lastDispatchTime) >= minInterval else {
                return false
            }
            state.isProcessing = true
            state.lastDispatchTime = now
            return true
        }

        guard shouldDispatch else { return }

        let extent = image.extent
        visionQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.dispatchLock.withLock { $0.isProcessing = false }
            }
            self.detectLips(in: image, extent: extent)
        }
    }

    /// Returns the most recent feathered lip mask matching `extent`, or `nil` if unavailable/stale.
    public func currentLipMask(for extent: CGRect) -> CIImage? {
        let now = CFAbsoluteTimeGetCurrent()
        return maskLock.withLock { state in
            guard let mask = state.maskImage,
                  state.extent == extent,
                  (now - state.timestamp) <= maskMaxAge else {
                return nil
            }
            return mask
        }
    }

    /// Clears any cached lip mask (e.g. when lip tint is disabled).
    public func reset() {
        maskLock.withLock { state in
            state.maskImage = nil
            state.extent = .zero
            state.timestamp = 0
        }
    }

    // MARK: - Private Vision Processing (visionQueue only)

    private func detectLips(in image: CIImage, extent: CGRect) {
        guard extent.width > 0, extent.height > 0 else { return }

        let handler = VNImageRequestHandler(ciImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([landmarksRequest])
        } catch {
            clearMask()
            return
        }

        guard let faces = landmarksRequest.results, !faces.isEmpty else {
            clearMask()
            return
        }

        guard let maskImage = renderFeatheredLipMask(faces: faces, extent: extent) else {
            clearMask()
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        maskLock.withLock { state in
            state.maskImage = maskImage
            state.extent = extent
            state.timestamp = now
        }
    }

    private func clearMask() {
        maskLock.withLock { state in
            state.maskImage = nil
            state.timestamp = 0
        }
    }

    private func renderFeatheredLipMask(faces: [VNFaceObservation], extent: CGRect) -> CIImage? {
        // Render mask at downscaled resolution (~360px max side) for <0.2ms CPU cost,
        // then scale back up and Gaussian-feather in CoreImage.
        let maxMaskDim: CGFloat = 360.0
        let scale = min(1.0, maxMaskDim / max(extent.width, extent.height))
        let maskWidth = max(1, Int((extent.width * scale).rounded()))
        let maskHeight = max(1, Int((extent.height * scale).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: maskWidth,
            height: maskHeight,
            bitsPerComponent: 8,
            bytesPerRow: maskWidth,
            space: Self.grayColorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(gray: 0.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: maskWidth, height: maskHeight))
        ctx.setFillColor(gray: 1.0, alpha: 1.0)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        var drewAnyLip = false
        let widthF = CGFloat(maskWidth)
        let heightF = CGFloat(maskHeight)

        for face in faces {
            guard let landmarks = face.landmarks,
                  let outerLips = landmarks.outerLips,
                  outerLips.pointCount >= 3 else {
                continue
            }

            let box = face.boundingBox
            let path = CGMutablePath()

            addClosedSmoothPolygon(
                points: outerLips.normalizedPoints,
                boundingBox: box,
                width: widthF,
                height: heightF,
                to: path
            )

            // Subtract inner mouth opening using even-odd fill so teeth stay uncolored while talking.
            if let innerLips = landmarks.innerLips, innerLips.pointCount >= 3 {
                addClosedSmoothPolygon(
                    points: innerLips.normalizedPoints,
                    boundingBox: box,
                    width: widthF,
                    height: heightF,
                    to: path
                )
            }

            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
            drewAnyLip = true
        }

        guard drewAnyLip, let cgMask = ctx.makeImage() else {
            return nil
        }

        let invScaleX = extent.width / widthF
        let invScaleY = extent.height / heightF
        let blurRadius = max(2.5, min(extent.width, extent.height) * 0.0045)

        return CIImage(cgImage: cgMask)
            .transformed(by: CGAffineTransform(scaleX: invScaleX, y: invScaleY))
            .transformed(by: CGAffineTransform(translationX: extent.origin.x, y: extent.origin.y))
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: NSNumber(value: blurRadius)])
            .cropped(to: extent)
    }

    private func addClosedSmoothPolygon(
        points: [CGPoint],
        boundingBox: CGRect,
        width: CGFloat,
        height: CGFloat,
        to path: CGMutablePath
    ) {
        guard points.count >= 3 else { return }

        let mapped: [CGPoint] = points.map { pt in
            let x = (boundingBox.origin.x + pt.x * boundingBox.width) * width
            let y = (boundingBox.origin.y + pt.y * boundingBox.height) * height
            return CGPoint(x: x, y: y)
        }

        let firstMid = CGPoint(
            x: (mapped[0].x + mapped[1].x) * 0.5,
            y: (mapped[0].y + mapped[1].y) * 0.5
        )
        path.move(to: firstMid)

        for i in 1..<mapped.count {
            let current = mapped[i]
            let next = mapped[(i + 1) % mapped.count]
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: current)
        }
        path.addQuadCurve(to: firstMid, control: mapped[0])
        path.closeSubpath()
    }
}
