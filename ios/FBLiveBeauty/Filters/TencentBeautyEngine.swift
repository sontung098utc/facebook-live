import Combine
import CoreGraphics
import CoreVideo
import Foundation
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
        smooth: Float = 36,
        whiten: Float = 34,
        ruddy: Float = 22,
        slimFace: Float = 28,
        bigEyes: Float = 20,
        noseSlim: Float = 18,
        lipstick: Float = 28,
        blush: Float = 15,
        clarity: Float = 45,
        sharpen: Float = 40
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
        self.smooth = try container.decodeIfPresent(Float.self, forKey: .smooth) ?? 36
        self.whiten = try container.decodeIfPresent(Float.self, forKey: .whiten) ?? 34
        self.ruddy = try container.decodeIfPresent(Float.self, forKey: .ruddy) ?? 22
        self.slimFace = try container.decodeIfPresent(Float.self, forKey: .slimFace) ?? 28
        self.bigEyes = try container.decodeIfPresent(Float.self, forKey: .bigEyes) ?? 20
        self.noseSlim = try container.decodeIfPresent(Float.self, forKey: .noseSlim) ?? 18
        self.lipstick = try container.decodeIfPresent(Float.self, forKey: .lipstick) ?? 28
        self.blush = try container.decodeIfPresent(Float.self, forKey: .blush) ?? 15
        self.clarity = try container.decodeIfPresent(Float.self, forKey: .clarity) ?? 45
        self.sharpen = try container.decodeIfPresent(Float.self, forKey: .sharpen) ?? 40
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

    /// Chuẩn TikTok sắc nét: mịn tự nhiên không nhòe, trắng hồng trong veo, sắc nét mắt/tóc/sản phẩm.
    public static let tiktokDefault = TencentBeautyParams()

    public static let natural = TencentBeautyParams(
        smooth: 26,
        whiten: 24,
        ruddy: 16,
        slimFace: 16,
        bigEyes: 12,
        noseSlim: 12,
        lipstick: 18,
        blush: 10,
        clarity: 40,
        sharpen: 35
    )
}

/// Thread-safe wrapper around Tencent Beauty AR (`TEBeautyKit` / `XMagic`) for real-time `CVPixelBuffer` processing.
public final class TencentBeautyEngine: ObservableObject, @unchecked Sendable {
    public static let shared = TencentBeautyEngine()

    private static let paramsStorageKey = "com.internal.fblivebeauty.tencent.beautyParams"

    private struct EngineState {
        var isInitializing: Bool = false
        var isReady: Bool = false
        var isEnabled: Bool = false
        var lastRenderSize: CGSize = .zero
        var clarity: Float = 45
        var sharpen: Float = 40
        #if canImport(TEBeautyKit)
        var beautyKit: TEBeautyKit?
        #endif
    }

    private let stateLock: OSAllocatedUnfairLock<EngineState>
    private let userDefaults: UserDefaults

    @Published public private(set) var isReady: Bool = false
    @Published public var params: TencentBeautyParams {
        didSet {
            let clamped = params.clamped
            if clamped != params {
                params = clamped
                return
            }
            stateLock.withLock { state in
                state.clarity = clamped.clarity
                state.sharpen = clamped.sharpen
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
        stateLock.withLock { ($0.clarity, $0.sharpen) }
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
            initialState: EngineState(
                clarity: initial.clarity,
                sharpen: initial.sharpen
            )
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

        let initialParams = self.params
        let proMode = EffectMode(rawValue: 1) ?? EffectMode(rawValue: 0)!
        TEBeautyKit.createXMagic(proMode) { [weak self] beautyKit in
            guard let self else { return }
            guard let beautyKit else {
                self.stateLock.withLock { $0.isInitializing = false }
                return
            }

            beautyKit.enableBeauty(true)
            self.stateLock.withLock { state in
                state.beautyKit = beautyKit
                state.isInitializing = false
                state.isReady = true
                state.lastRenderSize = .zero
            }

            self.applyParamsToKit(initialParams)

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

    /// Resets Tencent beauty sliders to the crisp default TikTok live look.
    @MainActor
    public func resetToDefault() {
        self.params = .tiktokDefault
    }

    /// Resets all Tencent beauty sliders to 0 (no beauty).
    @MainActor
    public func resetToZero() {
        self.params = .zero
    }

    /// Processes a camera `CVPixelBuffer` through `TEBeautyKit` on the video rendering queue.
    /// Synchronizes `TEBeautyKit.setRenderSize(_:)` to the exact pixel buffer dimensions so frames
    /// are always rendered at full native HD/FHD resolution without downscale blur.
    public func processPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        #if canImport(TEBeautyKit)
        let width = Int32(CVPixelBufferGetWidth(pixelBuffer))
        let height = Int32(CVPixelBufferGetHeight(pixelBuffer))
        guard width > 0, height > 0 else { return nil }

        let renderSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        let (kit, needsResize): (TEBeautyKit?, Bool) = stateLock.withLock { state in
            guard state.isReady, state.isEnabled, let kit = state.beautyKit else {
                return (nil, false)
            }
            if state.lastRenderSize != renderSize {
                state.lastRenderSize = renderSize
                return (kit, true)
            }
            return (kit, false)
        }
        guard let kit else { return nil }

        if needsResize {
            kit.setRenderSize(renderSize)
        }

        guard let originTopLeft = YtLightImageOrigin(rawValue: 0),
              let rotation0 = YtLightDeviceCameraOrientation(rawValue: 0) else {
            return nil
        }

        let output = kit.processPixelData(
            pixelBuffer,
            pixelDataWidth: width,
            pixelDataHeight: height,
            with: originTopLeft,
            with: rotation0
        )
        return output?.pixelData?.data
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
        Task { @MainActor [weak self] in
            self?.isReady = false
        }
        #endif
    }

    // MARK: - Private Helpers

    private func saveParams(_ value: TencentBeautyParams) {
        if let data = try? JSONEncoder().encode(value) {
            userDefaults.set(data, forKey: Self.paramsStorageKey)
        }
    }

    private func applyParamsToKit(_ value: TencentBeautyParams) {
        #if canImport(TEBeautyKit)
        let kit: TEBeautyKit? = stateLock.withLock { $0.beautyKit }
        guard let kit else { return }

        let items: [(String, Float)] = [
            (BEAUTY_SMOOTH, value.smooth),
            (BEAUTY_WHITEN, value.whiten),
            ("beauty.ruddy", value.ruddy),
            ("basicV7.natureFace", value.slimFace),
            ("basicV7.enlargeEye", value.bigEyes),
            ("basicV7.thinNose", value.noseSlim),
            (BEAUTY_MOUTH_LIPSTICK, value.lipstick),
            (BEAUTY_FACE_RED_CHEEK, value.blush),
            ("smooth.sharpen", value.sharpen)
        ]

        let sdkParams: [TESDKParam] = items.map { name, amount in
            let param = TESDKParam()
            param.effectName = name
            param.effectValue = Int32(amount.rounded())
            return param
        }
        kit.setEffectList(sdkParams)
        #endif
    }
}
