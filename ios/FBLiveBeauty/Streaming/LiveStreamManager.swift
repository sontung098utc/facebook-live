import AVFoundation
import Foundation
import HaishinKit
import SwiftUI
import UIKit
import VideoToolbox

/// Trạng thái kết nối và phát sóng RTMPS.
public enum StreamState: Equatable {
    case idle
    case connecting
    case live
    case reconnecting(attempt: Int)
    case error(String)
}

/// Quản lý toàn bộ pipeline Camera, Micro, Filter làm đẹp và phát sóng RTMPS lên Facebook Live.
@MainActor
public final class LiveStreamManager: ObservableObject {
    @Published public var state: StreamState = .idle
    @Published public var isFrontCamera: Bool = true
    @Published public var isMirrored: Bool = true
    @Published public var exposureBias: Float = 0.15
    @Published public var liveDurationSeconds: Int = 0
    @Published public var currentBitrateKbps: Int = 0
    @Published public var thermalWarning: String? = nil

    public let rtmpStream: RTMPStream

    private let rtmpConnection: RTMPConnection
    private let beautyEffect: BeautyVideoEffect

    private var currentCameraDevice: AVCaptureDevice?
    private var activeProfile: StreamProfile?
    private var isSessionConfigured: Bool = false
    private var isManuallyStopping: Bool = false

    private var reconnectAttempt: Int = 0
    private let maxReconnectAttempts: Int = 5
    private var reconnectTask: Task<Void, Never>?

    private var metricsTimer: Timer?
    private var liveStartDate: Date?

    public init() {
        let connection = RTMPConnection()
        self.rtmpConnection = connection
        self.rtmpStream = RTMPStream(connection: connection)
        self.beautyEffect = BeautyVideoEffect(settings: .brightClear)

        rtmpConnection.addEventListener(
            .rtmpStatus,
            selector: #selector(rtmpStatusHandler(_:)),
            observer: self
        )
        rtmpConnection.addEventListener(
            .ioError,
            selector: #selector(ioErrorHandler(_:)),
            observer: self
        )
        rtmpStream.addEventListener(
            .rtmpStatus,
            selector: #selector(rtmpStatusHandler(_:)),
            observer: self
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(thermalStateDidChange(_:)),
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil
        )
        updateThermalWarning()
    }

    deinit {
        rtmpConnection.removeEventListener(
            .rtmpStatus,
            selector: #selector(rtmpStatusHandler(_:)),
            observer: self
        )
        rtmpConnection.removeEventListener(
            .ioError,
            selector: #selector(ioErrorHandler(_:)),
            observer: self
        )
        rtmpStream.removeEventListener(
            .rtmpStatus,
            selector: #selector(rtmpStatusHandler(_:)),
            observer: self
        )
        rtmpStream.screen.stopRunning()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Public API

    /// Cấu hình AVAudioSession, Camera, Micro và BeautyVideoEffect (an toàn khi gọi nhiều lần).
    public func configureSession() {
        guard !isSessionConfigured else { return }

        configureAudioSession()

        // Tắt Wide Color P3 để ép chuẩn sRGB/Rec.709 đồng nhất với Facebook Live,
        // đồng thời luôn quay cảm biến ở 1080p (fallback 720p nếu máy không hỗ trợ) để tránh sensor binning mờ.
        rtmpStream.configuration { session in
            session.automaticallyConfiguresCaptureDeviceForWideColor = false
            if session.canSetSessionPreset(.hd1920x1080) {
                session.sessionPreset = .hd1920x1080
            } else if session.canSetSessionPreset(.hd1280x720) {
                session.sessionPreset = .hd1280x720
            }
        }

        // Bật chế độ offscreen để HaishinKit 1.9.1 chạy pipeline CoreImage VideoEffect (mặc định .passthrough sẽ bỏ qua filter).
        var mixerSettings = rtmpStream.videoMixerSettings
        mixerSettings.mode = .offscreen
        rtmpStream.videoMixerSettings = mixerSettings

        rtmpStream.screen.size = CGSize(
            width: StreamResolution.fhd1080.width,
            height: StreamResolution.fhd1080.height
        )
        rtmpStream.screen.frameRate = 30

        rtmpStream.frameRate = 30
        rtmpStream.sessionPreset = .hd1920x1080
        rtmpStream.videoOrientation = .portrait

        applyCodecSettings(for: .fhd1080)

        // Đăng ký BeautyVideoEffect trên luồng RTMPStream để cả preview và encoder H.264 đều nhận frame đã làm đẹp.
        _ = rtmpStream.registerVideoEffect(beautyEffect)
        rtmpStream.screen.startRunning()

        if let audioDevice = AVCaptureDevice.default(for: .audio) {
            rtmpStream.attachAudio(audioDevice) { _, error in
                if let error {
                    #if DEBUG
                    print("[LiveStreamManager] Audio attach error: \(error.localizedDescription)")
                    #endif
                }
            }
        }

        attachCamera(position: isFrontCamera ? .front : .back)
        isSessionConfigured = true
    }

    /// Cập nhật thông số làm đẹp thời gian thực (an toàn đa luồng).
    public func updateBeautySettings(_ settings: BeautySettings) {
        beautyEffect.settings = settings
    }

    /// Bắt đầu phát trực tiếp RTMPS lên Facebook với cấu hình kênh đã chọn.
    public func startStream(profile: StreamProfile) {
        let cleanURL = profile.rtmpURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKey = profile.streamKey.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanURL.isEmpty, !cleanKey.isEmpty else {
            state = .error("Vui lòng nhập đầy đủ URL RTMPS và Stream Key Facebook.")
            return
        }

        if !isSessionConfigured {
            configureSession()
        }

        reconnectTask?.cancel()
        reconnectTask = nil
        isManuallyStopping = false
        reconnectAttempt = 0
        activeProfile = profile

        rtmpStream.configuration { session in
            session.automaticallyConfiguresCaptureDeviceForWideColor = false
            if session.canSetSessionPreset(.hd1920x1080) {
                session.sessionPreset = .hd1920x1080
            } else if session.canSetSessionPreset(.hd1280x720) {
                session.sessionPreset = .hd1280x720
            }
        }
        var mixerSettings = rtmpStream.videoMixerSettings
        mixerSettings.mode = .offscreen
        rtmpStream.videoMixerSettings = mixerSettings

        // Luôn giữ offscreen render & camera input ở 1080x1920 sắc nét; encoder H.264 tự xuất 720p/1080p theo profile.
        rtmpStream.screen.size = CGSize(
            width: StreamResolution.fhd1080.width,
            height: StreamResolution.fhd1080.height
        )
        rtmpStream.screen.frameRate = 30
        rtmpStream.screen.startRunning()

        rtmpStream.sessionPreset = .hd1920x1080
        rtmpStream.frameRate = 30
        rtmpStream.videoOrientation = .portrait
        applyCodecSettings(for: profile.resolution)
        applyMirrorSetting()
        if let device = currentCameraDevice {
            Self.configureCaptureDeviceColorAndExposure(for: device, exposureBias: exposureBias)
        }

        liveDurationSeconds = 0
        currentBitrateKbps = 0
        liveStartDate = nil
        state = .connecting
        UIApplication.shared.isIdleTimerDisabled = true

        rtmpConnection.connect(cleanURL)
    }

    /// Dừng phát trực tiếp và giữ nguyên preview camera.
    public func stopStream() {
        isManuallyStopping = true
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        activeProfile = nil

        stopMetricsTimer()
        rtmpStream.close()
        rtmpConnection.close()

        liveDurationSeconds = 0
        currentBitrateKbps = 0
        liveStartDate = nil
        UIApplication.shared.isIdleTimerDisabled = false
        state = .idle
    }

    /// Chuyển đổi camera trước / sau.
    public func toggleCamera() {
        isFrontCamera.toggle()
        isMirrored = isFrontCamera
        attachCamera(position: isFrontCamera ? .front : .back)
    }

    /// Bật / tắt lật gương xem trước cục bộ (luồng phát Facebook Live luôn giữ đúng chiều chữ).
    public func toggleMirror() {
        isMirrored.toggle()
    }

    /// Điều chỉnh bù sáng phần cứng (EV) của cảm biến camera (-1.0 ... +1.5 EV).
    public func setExposureBias(_ bias: Float) {
        let clamped = max(-1.0, min(1.5, bias))
        exposureBias = clamped
        guard let device = currentCameraDevice else { return }
        Self.applyExposureTargetBias(clamped, to: device)
    }

    /// Lấy nét & đo sáng tại điểm chạm (hỗ trợ cả toạ độ chuẩn hoá 0...1 hoặc toạ độ màn hình).
    public func focus(at point: CGPoint) {
        guard let device = currentCameraDevice else { return }

        let normalized: CGPoint
        if point.x > 1.0 || point.y > 1.0 {
            let bounds = UIScreen.main.bounds
            let width = max(bounds.width, 1)
            let height = max(bounds.height, 1)
            normalized = CGPoint(
                x: max(0, min(1, point.x / width)),
                y: max(0, min(1, point.y / height))
            )
        } else {
            normalized = CGPoint(
                x: max(0, min(1, point.x)),
                y: max(0, min(1, point.y))
            )
        }

        // Chuyển toạ độ màn hình portrait sang hệ toạ độ cảm biến camera (tính đến trạng thái lật gương preview).
        let devicePoint = CGPoint(
            x: max(0, min(1, normalized.y)),
            y: max(0, min(1, isMirrored ? normalized.x : (1.0 - normalized.x)))
        )

        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                } else if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
            }

            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
                if device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                } else if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
            }

            let clampedBias = max(
                device.minExposureTargetBias,
                min(device.maxExposureTargetBias, exposureBias)
            )
            device.setExposureTargetBias(clampedBias, completionHandler: nil)
        } catch {
            #if DEBUG
            print("[LiveStreamManager] Focus configuration failed: \(error.localizedDescription)")
            #endif
        }
    }

    // MARK: - Private Camera & Codec Setup

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .videoChat,
                options: [.defaultToSpeaker, .allowBluetooth]
            )
            try session.setActive(true)
        } catch {
            #if DEBUG
            print("[LiveStreamManager] AVAudioSession setup error: \(error.localizedDescription)")
            #endif
        }
    }

    private func applyCodecSettings(for resolution: StreamResolution) {
        var videoSettings = rtmpStream.videoSettings
        videoSettings.videoSize = CGSize(width: resolution.width, height: resolution.height)
        videoSettings.bitRate = resolution.bitrate
        videoSettings.profileLevel = kVTProfileLevel_H264_High_AutoLevel as String
        videoSettings.scalingMode = .trim
        videoSettings.bitRateMode = .average
        videoSettings.maxKeyFrameIntervalDuration = 2
        videoSettings.allowFrameReordering = false
        rtmpStream.videoSettings = videoSettings

        var audioSettings = rtmpStream.audioSettings
        audioSettings.bitRate = 128_000
        rtmpStream.audioSettings = audioSettings
    }

    private func attachCamera(position: AVCaptureDevice.Position) {
        let device = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: position
        ) ?? AVCaptureDevice.default(for: .video)

        currentCameraDevice = device

        let targetBias = exposureBias
        rtmpStream.attachCamera(device) { videoUnit, error in
            if let error {
                #if DEBUG
                print("[LiveStreamManager] Camera attach error: \(error.localizedDescription)")
                #endif
                return
            }
            // Smart Mirror Split: luôn giữ luồng capture/phát sóng RTMPS KHÔNG lật gương để chữ trên sản phẩm đúng chiều.
            videoUnit?.isVideoMirrored = false
            if let attachedDevice = device {
                Self.configureCaptureDeviceColorAndExposure(
                    for: attachedDevice,
                    exposureBias: targetBias
                )
            }
        }
        rtmpStream.videoOrientation = .portrait
        applyMirrorSetting()
    }

    /// Cấu hình không gian màu sRGB (khắc phục lỗi lệch màu P3 -> tối/xỉn trên Facebook Live),
    /// bù sáng phần cứng EV (khắc phục mặt tối trong phòng), tự động nâng sáng thiếu sáng và lấy nét/đo sáng liên tục.
    nonisolated private static func configureCaptureDeviceColorAndExposure(
        for device: AVCaptureDevice,
        exposureBias: Float
    ) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            if device.activeFormat.supportedColorSpaces.contains(.sRGB) {
                device.activeColorSpace = .sRGB
            }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if device.isLowLightBoostSupported {
                device.automaticallyEnablesLowLightBoostWhenAvailable = true
            }
            let clampedBias = max(
                device.minExposureTargetBias,
                min(device.maxExposureTargetBias, exposureBias)
            )
            device.setExposureTargetBias(clampedBias, completionHandler: nil)
        } catch {
            #if DEBUG
            print("[LiveStreamManager] Default camera config error: \(error.localizedDescription)")
            #endif
        }
    }

    nonisolated private static func applyExposureTargetBias(
        _ bias: Float,
        to device: AVCaptureDevice
    ) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            let clampedBias = max(
                device.minExposureTargetBias,
                min(device.maxExposureTargetBias, bias)
            )
            device.setExposureTargetBias(clampedBias, completionHandler: nil)
        } catch {
            #if DEBUG
            print("[LiveStreamManager] Exposure bias update failed: \(error.localizedDescription)")
            #endif
        }
    }

    /// Luôn giữ luồng capture/phát sóng không lật gương (lật gương chỉ áp dụng trên CameraPreviewView).
    private func applyMirrorSetting() {
        rtmpStream.videoCapture(for: 0)?.isVideoMirrored = false
    }

    // MARK: - RTMP Event Handlers

    @objc
    nonisolated private func rtmpStatusHandler(_ notification: Notification) {
        let event = Event.from(notification)
        guard let data = event.data as? ASObject,
              let code = data["code"] as? String else {
            return
        }

        Task { @MainActor [weak self] in
            self?.handleRTMPStatus(code: code)
        }
    }

    @objc
    nonisolated private func ioErrorHandler(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.handleConnectionInterrupted()
        }
    }

    private func handleRTMPStatus(code: String) {
        switch code {
        case RTMPConnection.Code.connectSuccess.rawValue:
            guard let profile = activeProfile else { return }
            let streamKey = profile.streamKey.trimmingCharacters(in: .whitespacesAndNewlines)
            reconnectAttempt = 0
            rtmpStream.publish(streamKey)
            transitionToLive()

        case RTMPStream.Code.publishStart.rawValue:
            transitionToLive()

        case RTMPStream.Code.publishBadName.rawValue,
             RTMPConnection.Code.connectRejected.rawValue:
            isManuallyStopping = true
            reconnectTask?.cancel()
            reconnectTask = nil
            stopMetricsTimer()
            rtmpStream.close()
            rtmpConnection.close()
            UIApplication.shared.isIdleTimerDisabled = false
            state = .error("Stream Key không hợp lệ hoặc bị Facebook từ chối. Vui lòng kiểm tra lại.")

        case RTMPConnection.Code.connectFailed.rawValue,
             RTMPConnection.Code.connectClosed.rawValue:
            handleConnectionInterrupted()

        default:
            break
        }
    }

    private func transitionToLive() {
        if liveStartDate == nil {
            liveStartDate = Date()
        }
        state = .live
        UIApplication.shared.isIdleTimerDisabled = true
        startMetricsTimer()
    }

    private func handleConnectionInterrupted() {
        guard !isManuallyStopping, let profile = activeProfile else {
            return
        }

        stopMetricsTimer()
        reconnectAttempt += 1

        guard reconnectAttempt <= maxReconnectAttempts else {
            activeProfile = nil
            UIApplication.shared.isIdleTimerDisabled = false
            state = .error("Mất kết nối Facebook Live sau \(maxReconnectAttempts) lần thử lại.")
            return
        }

        state = .reconnecting(attempt: reconnectAttempt)

        let delaySeconds = min(pow(2.0, Double(reconnectAttempt - 1)) * 2.0, 16.0)
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.performReconnect(profile: profile)
        }
    }

    private func performReconnect(profile: StreamProfile) {
        guard !isManuallyStopping else { return }
        let cleanURL = profile.rtmpURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty else { return }

        rtmpConnection.close()
        rtmpConnection.connect(cleanURL)
    }

    // MARK: - Metrics & Thermal Monitoring

    private func startMetricsTimer() {
        guard metricsTimer == nil else { return }
        metricsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let start = self.liveStartDate {
                    self.liveDurationSeconds = max(0, Int(Date().timeIntervalSince(start)))
                }
                let bytesPerSec = Int(self.rtmpConnection.currentBytesOutPerSecond)
                self.currentBitrateKbps = max(0, (bytesPerSec * 8) / 1000)
            }
        }
    }

    private func stopMetricsTimer() {
        metricsTimer?.invalidate()
        metricsTimer = nil
        currentBitrateKbps = 0
    }

    @objc
    nonisolated private func thermalStateDidChange(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.updateThermalWarning()
        }
    }

    private func updateThermalWarning() {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair:
            thermalWarning = nil
        case .serious:
            thermalWarning = "Máy đang hơi nóng. Nên giảm độ sáng màn hình hoặc phát 720p để ổn định."
        case .critical:
            thermalWarning = "Cảnh báo quá nhiệt! Máy rất nóng, luồng live có thể bị giảm khung hình."
        @unknown default:
            thermalWarning = nil
        }
    }
}
