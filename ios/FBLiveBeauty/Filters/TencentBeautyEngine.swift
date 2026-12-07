import Combine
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

    /// Mịn da (`smooth.smooth`)
    public var smooth: Float
    /// Trắng da (`beauty.whiten`)
    public var whiten: Float
    /// Hồng hào (`beauty.ruddy`)
    public var ruddy: Float
    /// Bóp mặt V-line (`basicV7.natureFace`)
    public var slimFace: Float
    /// To mắt (`basicV7.enlargeEye`)
    public var bigEyes: Float
    /// Nâng / thon mũi (`basicV7.thinNose`)
    public var noseSlim: Float
    /// Son môi tự nhiên (`beauty.faceFeatureLipsLut`)
    public var lipstick: Float
    /// Má hồng (`beauty.faceFeatureRedCheek`)
    public var blush: Float

    public init(
        smooth: Float = 55,
        whiten: Float = 45,
        ruddy: Float = 25,
        slimFace: Float = 30,
        bigEyes: Float = 20,
        noseSlim: Float = 20,
        lipstick: Float = 30,
        blush: Float = 15
    ) {
        self.smooth = smooth
        self.whiten = whiten
        self.ruddy = ruddy
        self.slimFace = slimFace
        self.bigEyes = bigEyes
        self.noseSlim = noseSlim
        self.lipstick = lipstick
        self.blush = blush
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
            blush: c(blush)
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
        blush: 0
    )

    public static let tiktokDefault = TencentBeautyParams()

    public static let natural = TencentBeautyParams(
        smooth: 40,
        whiten: 30,
        ruddy: 18,
        slimFace: 18,
        bigEyes: 12,
        noseSlim: 12,
        lipstick: 20,
        blush: 10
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
        #if canImport(TEBeautyKit)
        var beautyKit: TEBeautyKit?
        #endif
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: EngineState())
    private let userDefaults: UserDefaults

    @Published public private(set) var isReady: Bool = false
    @Published public var params: TencentBeautyParams {
        didSet {
            let clamped = params.clamped
            if clamped != params {
                params = clamped
                return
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
        if let data = userDefaults.data(forKey: Self.paramsStorageKey),
           let decoded = try? JSONDecoder().decode(TencentBeautyParams.self, from: data) {
            self._params = Published(initialValue: decoded.clamped)
        } else {
            self._params = Published(initialValue: .tiktokDefault)
        }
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

    /// Resets Tencent beauty sliders to the default TikTok live look.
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
    /// Returns the processed `CVPixelBuffer`, or `nil` if Tencent Beauty AR is inactive or unavailable.
    public func processPixelBuffer(_ pixelBuffer: CVPixelBuffer) -> CVPixelBuffer? {
        #if canImport(TEBeautyKit)
        let kit: TEBeautyKit? = stateLock.withLock { state in
            guard state.isReady, state.isEnabled else { return nil }
            return state.beautyKit
        }
        guard let kit else { return nil }

        let width = Int32(CVPixelBufferGetWidth(pixelBuffer))
        let height = Int32(CVPixelBufferGetHeight(pixelBuffer))
        guard width > 0, height > 0 else { return nil }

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
            (BEAUTY_FACE_RED_CHEEK, value.blush)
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
