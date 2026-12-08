import Combine
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal
import os
#if canImport(TEBeautyKit)
import TEBeautyKit
#endif
#if canImport(XMagic)
import XMagic
#endif

/// Structured TikTok-grade Tencent Beauty AR parameters (each slider in 0...100).
public struct TencentBeautyParams: Codable, Equatable, Sendable {
    public static let range: ClosedRange<Float> = 0...100

    /// Mịn da (`BEAUTY_SMOOTH`)
    public var smooth: Float
    /// Trắng da (`BEAUTY_WHITEN`)
    public var whiten: Float
    /// Hồng hào (`beauty.ruddy`)
    public var ruddy: Float
    /// Bóp mặt V-line (`basicV7.natureFace`)
    public var slimFace: Float
    /// To mắt (`basicV7.enlargeEye`)
    public var bigEyes: Float
    /// Nâng / thon mũi (`basicV7.thinNose`)
    public var noseSlim: Float
    /// Son môi tự nhiên (`BEAUTY_MOUTH_LIPSTICK`)
    public var lipstick: Float
    /// Má hồng (`BEAUTY_FACE_RED_CHEEK`)
    public var blush: Float
    /// Độ trong trẻo (khử mờ/đục, tăng tương phản trong veo, 0...100)
    public var clarity: Float
    /// Độ sắc nét (`smooth.sharpen` + luminance sharpen, 0...100)
    public var sharpen: Float

    public init(
        smooth: Float = 50,
        whiten: Float = 55,
        ruddy: Float = 25,
        slimFace: Float = 25,
        bigEyes: Float = 15,
        noseSlim: Float = 15,
        lipstick: Float = 35,
        blush: Float = 20,
        clarity: Float = 55,
        sharpen: Float = 50
    ) {
        self.smooth = smooth
        self.whiten = whiten
        self.ruddy = ruddy
        self.slimFace = slimFace
        self.bigEyes = bigEyes
        self.noseSlim = noseSlim
        self.lipstick = lipstick
        self.blush = blush
        self.clarity = clarity
        self.sharpen = sharpen
    }

    private enum CodingKeys: String, CodingKey {
        case smooth, whiten, ruddy, slimFace, bigEyes, noseSlim, lipstick, blush, clarity, sharpen
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.smooth = try container.decodeIfPresent(Float.self, forKey: .smooth) ?? 50
        self.whiten = try container.decodeIfPresent(Float.self, forKey: .whiten) ?? 55
        self.ruddy = try container.decodeIfPresent(Float.self, forKey: .ruddy) ?? 25
        self.slimFace = try container.decodeIfPresent(Float.self, forKey: .slimFace) ?? 25
        self.bigEyes = try container.decodeIfPresent(Float.self, forKey: .bigEyes) ?? 15
        self.noseSlim = try container.decodeIfPresent(Float.self, forKey: .noseSlim) ?? 15
        self.lipstick = try container.decodeIfPresent(Float.self, forKey: .lipstick) ?? 35
        self.blush = try container.decodeIfPresent(Float.self, forKey: .blush) ?? 20
        self.clarity = try container.decodeIfPresent(Float.self, forKey: .clarity) ?? 55
        self.sharpen = try container.decodeIfPresent(Float.self, forKey: .sharpen) ?? 50
    }

    public var clamped: TencentBeautyParams {
        func c(_ v: Float) -> Float { min(max(v, 0), 100) }
        return TencentBeautyParams(
            smooth: c(smooth),
            whiten: c(whiten),
            ruddy: c(ruddy),
            slimFace: c(slimFace),
            bigEyes: c(bigEyes),
            noseSlim: c(noseSlim),
            lipstick: c(lipstick),
            blush: c(blush),
            clarity: c(clarity),
            sharpen: c(sharpen)
        )
    }

    public static let zero = TencentBeautyParams(
        smooth: 0,
        whiten: 0,
        ruddy: 0,
        slimFace: 0,
        bigEyes: 0,
        noseSlim: 0,
        lipstick: 0,
        blush: 0,
        clarity: 0,
        sharpen: 0
    )

    /// Chuẩn TikTok sáng trong: da trắng hồng mịn màng, môi hồng tự nhiên, mắt/tóc/sản phẩm sắc nét.
    public static let tiktokDefault = TencentBeautyParams()

    public static let natural = TencentBeautyParams(
        smooth: 35,
        whiten: 38,
        ruddy: 18,
        slimFace: 16,
        bigEyes: 10,
        noseSlim: 10,
        lipstick: 22,
        blush: 12,
        clarity: 48,
        sharpen: 42
    )
}

/// Thread-safe wrapper around Tencent Beauty AR (`TEBeautyKit` / `XMagic`) for real-time `CVPixelBuffer` processing.
/// Automatically converts camera YUV (`420v`/`420f`) frames into pooled `kCVPixelFormatType_32BGRA` buffers via
/// a single cached GPU `CIContext` + reusable `CVPixelBufferPool` so `TEBeautyKit.processPixelData` runs reliably
/// at 30fps with zero per-frame allocations or memory leaks.
public final class TencentBeautyEngine: ObservableObject, @unchecked Sendable {
    public static let shared = TencentBeautyEngine()

    private static let paramsStorageKey = "com.internal.fblivebeauty.tencent.beautyParams.v4"
    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Single cached GPU-backed `CIContext` with intermediate caching disabled for multi-hour zero-leak streaming.
    private static let sharedCIContext: CIContext = {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: sRGBColorSpace,
            .outputColorSpace: sRGBColorSpace,
            .cacheIntermediates: false
        ]
        if let metalDevice = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: metalDevice, options: options)
        }
        return CIContext(options: options)
    }()

    private struct EngineState {
        var isInitializing: Bool = false
        var isReady: Bool = false
        var isEnabled: Bool = false
        var lastRenderSize: CGSize = .zero
        var lastDebugStatus: String = "Chưa khởi tạo"
        var latestParams: TencentBeautyParams
        #if canImport(TEBeautyKit)
        var beautyKit: TEBeautyKit?
        #endif
    }

    private struct PoolState {
        var pool: CVPixelBufferPool?
        var width: Int = 0
        var height: Int = 0
    }

    private let stateLock: OSAllocatedUnfairLock<EngineState>
    private let poolLock = OSAllocatedUnfairLock(initialState: PoolState())
    private let userDefaults: UserDefaults

    @Published public private(set) var isReady: Bool = false
    @Published public private(set) var debugStatus: String = "Chưa khởi tạo"
    @Published public var params: TencentBeautyParams {
        didSet {
            let clamped = params.clamped
            if clamped != params {
                params = clamped
                return
            }
            stateLock.withLock { state in
                state.latestParams = clamped
            }
            saveParams(clamped)
            applyParamsToKit(clamped)
        }
    }

    /// Fast lock-checked readiness flag used on the real-time video rendering thread.
    public var isActiveForProcessing: Bool {
        stateLock.withLock { state in
            #if canImport(TEBeautyKit)
            return state.isReady && state.isEnabled && state.beautyKit != nil
            #else
            return false
            #endif
        }
    }

    /// Thread-safe snapshot of `(clarity, sharpen)` in `0...100` for post-Tencent crispness pass.
    public var currentClarityAndSharpen: (clarity: Float, sharpen: Float) {
        stateLock.withLock { ($0.latestParams.clarity, $0.latestParams.sharpen) }
    }

    /// Exposes the underlying `TEBeautyKit` instance (when active) for optional `TEPanelView` integration.
    public var underlyingBeautyKit: AnyObject? {
        stateLock.withLock { state in
            #if canImport(TEBeautyKit)
            return state.beautyKit
            #else
            return nil
            #endif
        }
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let initial: TencentBeautyParams
        if let data = userDefaults.data(forKey: Self.paramsStorageKey),
           let decoded = try? JSONDecoder().decode(TencentBeautyParams.self, from: data) {
            initial = decoded.clamped
        } else {
            initial = .tiktokDefault
        }
        self._params = Published(initialValue: initial)
        self.stateLock = OSAllocatedUnfairLock(
            initialState: EngineState(latestParams: initial)
        )
    }

    /// Initializes `TEBeautyKit` asynchronously after license activation succeeds.
    @MainActor
    public func initializeIfNeeded() {
        #if canImport(TEBeautyKit)
        let shouldStart = stateLock.withLock { state -> Bool in
            if state.isReady || state.isInitializing {
                return false
            }
            state.isInitializing = true
            return true
        }
        guard shouldStart else { return }

        let proMode = EffectMode(rawValue: 1) ?? EffectMode(rawValue: 0)!
        TEBeautyKit.createXMagic(proMode) { [weak self] beautyKit in
            guard let self else { return }
            guard let beautyKit, beautyKit.xmagicApi != nil else {
                let errCode = XMagic.getInitErrorCode()
                self.stateLock.withLock { $0.isInitializing = false }
                self.updateDebugStatus("Lỗi khởi tạo XMagic (\(errCode))")
                return
            }

            beautyKit.enableBeauty(true)
            let currentParams = self.stateLock.withLock { state -> TencentBeautyParams in
                state.beautyKit = beautyKit
                state.isInitializing = false
                state.isReady = true
                state.lastRenderSize = .zero
                return state.latestParams
            }

            self.applyParams(currentParams, to: beautyKit)
            self.updateDebugStatus("Đã sẵn sàng (chờ frame)")

            Task { @MainActor [weak self] in
                self?.isReady = true
            }
        }
        #endif
    }

    /// Enables or disables Tencent Beauty AR processing without destroying the initialized instance.
    public func setEnabled(_ enabled: Bool) {
        stateLock.withLock { state in
            state.isEnabled = enabled
            #if canImport(TEBeautyKit)
            state.beautyKit?.enableBeauty(enabled)
            #endif
        }
    }

    /// Updates all structured TikTok beauty sliders and pushes them to `TEBeautyKit`.
    @MainActor
    public func updateParams(_ newParams: TencentBeautyParams) {
        self.params = newParams.clamped
    }

    /// Resets Tencent beauty sliders to the crisp bright TikTok live look.
    @MainActor
    public func resetToDefault() {
        self.params = .tiktokDefault
    }

    /// Resets all Tencent beauty sliders to 0 (no beauty).
    @MainActor
    public func resetToZero() {
        self.params = .zero
    }

    /// Processes a HaishinKit `CIImage` (and optional `CMSampleBuffer`) through `TEBeautyKit`
    /// by ensuring the input buffer is `kCVPixelFormatType_32BGRA` (using a reusable `CVPixelBufferPool`
    /// whenever the camera buffer is YUV `420v`/`420f`, oriented differently, or unavailable).
    public func processCIImage(_ image: CIImage, sampleBuffer: CMSampleBuffer?) -> CIImage? {
        #if canImport(TEBeautyKit)
        guard isActiveForProcessing else { return nil }

        let targetExtent = image.extent
        let targetWidth = Int(targetExtent.width.rounded())
        let targetHeight = Int(targetExtent.height.rounded())
        guard targetWidth > 0, targetHeight > 0 else { return nil }

        let inputBGRA: CVPixelBuffer
        if let sampleBuffer,
           let rawBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
           CVPixelBufferGetPixelFormatType(rawBuffer) == kCVPixelFormatType_32BGRA,
           CVPixelBufferGetWidth(rawBuffer) == targetWidth,
           CVPixelBufferGetHeight(rawBuffer) == targetHeight {
            inputBGRA = rawBuffer
        } else {
            guard let pooledBGRA = obtainBGRAPixelBuffer(width: targetWidth, height: targetHeight) else {
                return nil
            }
            let normalizedImage: CIImage
            if abs(targetExtent.origin.x) > 0.5 || abs(targetExtent.origin.y) > 0.5 {
                normalizedImage = image.transformed(
                    by: CGAffineTransform(translationX: -targetExtent.origin.x, y: -targetExtent.origin.y)
                )
            } else {
                normalizedImage = image
            }
            Self.sharedCIContext.render(
                normalizedImage,
                to: pooledBGRA,
                bounds: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
                colorSpace: Self.sRGBColorSpace
            )
            inputBGRA = pooledBGRA
        }

        guard let processedBuffer = processBGRAPixelBuffer(inputBGRA) else {
            return nil
        }

        var processedImage = CIImage(cvPixelBuffer: processedBuffer)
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
        return processedImage
        #else
        return nil
        #endif
    }

    /// Processes a `CVPixelBuffer` through `TEBeautyKit`, automatically converting non-BGRA (e.g. `420v`/`420f`)
    /// buffers into a pooled `kCVPixelFormatType_32BGRA` buffer first.
    public func processPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        #if canImport(TEBeautyKit)
        guard isActiveForProcessing else { return nil }

        if CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA {
            return processBGRAPixelBuffer(pixelBuffer)
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0,
              let pooledBGRA = obtainBGRAPixelBuffer(width: width, height: height) else {
            return nil
        }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        Self.sharedCIContext.render(
            ciImage,
            to: pooledBGRA,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            colorSpace: Self.sRGBColorSpace
        )
        return processBGRAPixelBuffer(pooledBGRA)
        #else
        return nil
        #endif
    }

    public func onResume() {
        #if canImport(TEBeautyKit)
        stateLock.withLock { $0.beautyKit?.onResume() }
        #endif
    }

    public func onPause() {
        #if canImport(TEBeautyKit)
        stateLock.withLock { $0.beautyKit?.onPause() }
        #endif
    }

    public func onDestroy() {
        #if canImport(TEBeautyKit)
        stateLock.withLock { state in
            state.beautyKit?.onDestroy()
            state.beautyKit = nil
            state.isReady = false
            state.isInitializing = false
            state.lastRenderSize = .zero
        }
        poolLock.withLock { state in
            state.pool = nil
            state.width = 0
            state.height = 0
        }
        Task { @MainActor [weak self] in
            self?.isReady = false
        }
        #endif
    }

    // MARK: - Private Helpers

    #if canImport(TEBeautyKit)
    private func processBGRAPixelBuffer(_ bgraBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        let width = Int32(CVPixelBufferGetWidth(bgraBuffer))
        let height = Int32(CVPixelBufferGetHeight(bgraBuffer))
        guard width > 0, height > 0 else { return nil }

        let renderSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        let (kit, needsResize, latestParams): (TEBeautyKit?, Bool, TencentBeautyParams) = stateLock.withLock { state in
            guard state.isReady, state.isEnabled, let kit = state.beautyKit else {
                return (nil, false, state.latestParams)
            }
            if state.lastRenderSize != renderSize {
                state.lastRenderSize = renderSize
                return (kit, true, state.latestParams)
            }
            return (kit, false, state.latestParams)
        }
        guard let kit else { return nil }

        if needsResize {
            kit.setRenderSize(renderSize)
            kit.enableBeauty(true)
            applyParams(latestParams, to: kit)
        }

        guard let originTopLeft = YtLightImageOrigin(rawValue: 0),
              let rotation0 = YtLightDeviceCameraOrientation(rawValue: 0) else {
            return nil
        }

        let output = kit.processPixelData(
            bgraBuffer,
            pixelDataWidth: width,
            pixelDataHeight: height,
            with: originTopLeft,
            with: rotation0
        )
        if let processed = output?.pixelData?.data {
            updateDebugStatus("Đang xử lý Beauty AI (\(width)x\(height))")
            return processed
        } else {
            let errCode = kit.xmagicApi?.getLatestProcessError() ?? -1
            updateDebugStatus("processPixelData nil (err \(errCode))")
            return nil
        }
    }
    #endif

    private func obtainBGRAPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        let pool: CVPixelBufferPool? = poolLock.withLock { state in
            if state.width == width, state.height == height, let existing = state.pool {
                return existing
            }
            let poolAttributes: [CFString: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey: 3
            ]
            let pixelBufferAttributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any],
                kCVPixelBufferMetalCompatibilityKey: true,
                kCVPixelBufferOpenGLESCompatibilityKey: true
            ]
            var newPool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(
                kCFAllocatorDefault,
                poolAttributes as CFDictionary,
                pixelBufferAttributes as CFDictionary,
                &newPool
            )
            guard status == kCVReturnSuccess, let createdPool = newPool else {
                return nil
            }
            state.pool = createdPool
            state.width = width
            state.height = height
            return createdPool
        }

        guard let pool else { return nil }
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        guard status == kCVReturnSuccess else { return nil }
        return pixelBuffer
    }

    private func saveParams(_ value: TencentBeautyParams) {
        if let data = try? JSONEncoder().encode(value) {
            userDefaults.set(data, forKey: Self.paramsStorageKey)
        }
    }

    private func applyParamsToKit(_ value: TencentBeautyParams) {
        #if canImport(TEBeautyKit)
        let kit: TEBeautyKit? = stateLock.withLock { $0.beautyKit }
        guard let kit else { return }
        applyParams(value, to: kit)
        #endif
    }

    #if canImport(TEBeautyKit)
    private static func beautyAssetPath(_ relativeSubpath: String) -> String? {
        if let bundlePath = Bundle.main.path(forResource: "LightCore", ofType: "bundle") {
            let full = (bundlePath as NSString).appendingPathComponent(relativeSubpath)
            if FileManager.default.fileExists(atPath: full) {
                return full
            }
        }
        let kitBundle = Bundle(for: TEBeautyKit.self)
        if let bundlePath = kitBundle.path(forResource: "LightCore", ofType: "bundle") {
            let full = (bundlePath as NSString).appendingPathComponent(relativeSubpath)
            if FileManager.default.fileExists(atPath: full) {
                return full
            }
        }
        return nil
    }

    private func applyParams(_ value: TencentBeautyParams, to kit: TEBeautyKit) {
        let lipstickPath = Self.beautyAssetPath("images/beauty/lips_shanhuju.png")
        let blushPath = Self.beautyAssetPath("images/beauty/saihong_peach.png")
        let skinHighlightValue = min(value.whiten * 0.55, 45.0)

        let items: [(String, Float, String?)] = [
            (BEAUTY_SMOOTH, value.smooth, nil),
            (BEAUTY_WHITEN, value.whiten, nil),
            (BEAUTY_ROSY, value.ruddy, nil),
            (BEAUTY_SKIN_HIGHLIGHT, skinHighlightValue, nil),
            (BEAUTY_FACE_NATURE, value.slimFace, nil),
            (BEAUTY_ENLARGE_EYE, value.bigEyes, nil),
            (BEAUTY_NOSE_THIN, value.noseSlim, nil),
            (BEAUTY_MOUTH_LIPSTICK, value.lipstick, lipstickPath),
            (BEAUTY_FACE_RED_CHEEK, value.blush, blushPath),
            (BEAUTY_CLEAR, value.clarity, nil),
            (BEAUTY_SHAPE, value.sharpen, nil)
        ]

        let sdkParams: [TESDKParam] = items.map { name, amount, resPath in
            let param = TESDKParam()
            param.effectName = name
            param.effectValue = Int32(amount.rounded())
            if let resPath {
                param.resourcePath = resPath
            }
            return param
        }
        kit.setEffectList(sdkParams)
    }
    #endif

    private func updateDebugStatus(_ status: String) {
        let changed = stateLock.withLock { state -> Bool in
            guard state.lastDebugStatus != status else { return false }
            state.lastDebugStatus = status
            return true
        }
        guard changed else { return }
        Task { @MainActor [weak self] in
            self?.debugStatus = status
        }
    }
}
