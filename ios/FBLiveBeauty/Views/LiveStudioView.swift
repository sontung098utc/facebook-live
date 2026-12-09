import SwiftUI
import UIKit

public struct LiveStudioView: View {
    @StateObject private var streamManager = LiveStreamManager()
    @StateObject private var presetStore = PresetStore()
    @StateObject private var profileStore = ProfileStore()
    @StateObject private var fbService = FacebookLiveService()
    @ObservedObject private var licenseStore = TencentLicenseStore.shared
    @ObservedObject private var tencentEngine = TencentBeautyEngine.shared

    @State private var showFilterSheet = false
    @State private var showChannelSheet = false
    @State private var showLicenseSheet = false
    @State private var showMissingProfileAlert = false
    @State private var showStopConfirmAlert = false
    @State private var isCreatingFacebookLive = false
    @State private var fbLiveErrorMessage: String?

    @State private var focusPoint: CGPoint?
    @State private var focusOpacity: Double = 0
    @State private var focusScale: CGFloat = 1.25
    @State private var focusDismissTask: Task<Void, Never>?

    @State private var mirrorHintMessage: String?
    @State private var mirrorHintTask: Task<Void, Never>?

    @State private var liveDotPulse = false

    @MainActor
    public init() {}

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Full-screen live camera preview
                CameraPreviewView(
                    rtmpStream: streamManager.rtmpStream,
                    isPreviewMirrored: streamManager.isMirrored,
                    onTapFocus: { point in
                        streamManager.focus(at: point)
                        triggerFocusReticle(at: point, in: geometry.size)
                    }
                )
                .ignoresSafeArea()

                // Tap-to-focus reticle animation
                if let focusPoint {
                    FocusReticleView()
                        .position(focusPoint)
                        .scaleEffect(focusScale)
                        .opacity(focusOpacity)
                        .allowsHitTesting(false)
                }

                // Subtle top and bottom scrims for legibility
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.black.opacity(0.55), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 180)

                    Spacer()

                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.68)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 240)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)

                // Main HUD overlay
                VStack(spacing: 10) {
                    topHUDBar
                        .padding(.horizontal, 16)
                        .padding(.top, 8)

                    beautyLicensePillRow
                        .padding(.horizontal, 16)

                    statusAndThermalBanners
                        .padding(.horizontal, 16)

                    if let mirrorHintMessage {
                        Text(mirrorHintMessage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
                            )
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                            .padding(.horizontal, 16)
                    }

                    Spacer()

                    bottomControls
                        .padding(.bottom, 14)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            streamManager.configureSession()
            streamManager.updateBeautySettings(presetStore.currentSettings)
        }
        .onChange(of: presetStore.currentSettings) { newSettings in
            streamManager.updateBeautySettings(newSettings)
        }
        .onChange(of: streamManager.state) { newState in
            if case .live = newState {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    liveDotPulse = true
                }
            } else {
                liveDotPulse = false
            }
        }
        .sheet(isPresented: $showFilterSheet) {
            FilterControlsSheet(
                presetStore: presetStore,
                streamManager: streamManager,
                licenseStore: licenseStore,
                tencentEngine: tencentEngine,
                onOpenLicense: {
                    showFilterSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        showLicenseSheet = true
                    }
                }
            )
        }
        .sheet(isPresented: $showChannelSheet) {
            ChannelManagerView(profileStore: profileStore, fbService: fbService)
        }
        .sheet(isPresented: $showLicenseSheet) {
            TencentLicenseSheet(licenseStore: licenseStore)
        }
        .alert("Chưa thiết lập kênh Live", isPresented: $showMissingProfileAlert) {
            Button("Thiết lập kênh") {
                showChannelSheet = true
            }
            Button("Để sau", role: .cancel) {}
        } message: {
            Text("Vui lòng đăng nhập Facebook hoặc thêm kênh có Stream Key hợp lệ trước khi bắt đầu phát trực tiếp.")
        }
        .alert("Không thể tạo phiên Live", isPresented: Binding(
            get: { fbLiveErrorMessage != nil },
            set: { if !$0 { fbLiveErrorMessage = nil } }
        )) {
            Button("Mở cài đặt kênh") {
                fbLiveErrorMessage = nil
                showChannelSheet = true
            }
            Button("Đóng", role: .cancel) {
                fbLiveErrorMessage = nil
            }
        } message: {
            Text(fbLiveErrorMessage ?? "")
        }
        .alert("Kết thúc phát trực tiếp?", isPresented: $showStopConfirmAlert) {
            Button("Dừng Live", role: .destructive) {
                triggerImpact(.medium)
                streamManager.stopStream()
                Task {
                    await fbService.endActiveLiveVideo()
                }
            }
            Button("Tiếp tục phát", role: .cancel) {}
        } message: {
            Text("Buổi phát trực tiếp hiện tại sẽ kết thúc ngay lập tức.")
        }
    }

    // MARK: - Top HUD

    private var beautyLicensePillRow: some View {
        HStack {
            Button {
                triggerImpact(.light)
                showLicenseSheet = true
            } label: {
                HStack(spacing: 6) {
                    switch licenseStore.status {
                    case .active:
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                        Text("Beauty AI")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                        Text("TikTok")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.green)

                    case .validating:
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            .scaleEffect(0.7)
                        Text("Đang kiểm tra License…")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)

                    case .notConfigured, .failed:
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 8, height: 8)
                        Text("Kích hoạt TikTok Beauty")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.orange)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.65))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            licenseStore.status.isActive
                                ? Color.green.opacity(0.45)
                                : Color.orange.opacity(0.45),
                            lineWidth: 1
                        )
                )
            }

            Spacer()
        }
    }

    private var topHUDBar: some View {
        HStack(alignment: .center, spacing: 10) {
            channelPillButton

            Spacer(minLength: 8)

            HStack(spacing: 10) {
                hudIconButton(
                    systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    label: "Lật gương xem trước (Live luôn đúng chiều chữ)",
                    isActive: streamManager.isMirrored
                ) {
                    triggerImpact(.light)
                    streamManager.toggleMirror()
                    showMirrorToast(isMirrored: streamManager.isMirrored)
                }

                hudIconButton(
                    systemName: "camera.rotate.fill",
                    label: "Đổi camera",
                    isActive: false
                ) {
                    triggerImpact(.light)
                    streamManager.toggleCamera()
                }
            }
        }
    }

    private var channelPillButton: some View {
        Button {
            triggerImpact(.light)
            showChannelSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: channelIconName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(
                        hasValidSelectedProfile
                            ? Color(red: 0.22, green: 0.58, blue: 1.0)
                            : .orange
                    )
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 1) {
                    if fbService.isLoggedIn {
                        if let target = fbService.selectedTarget {
                            Text(target.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)

                            Text("\(target.isPage ? "Fanpage" : "Nick cá nhân") • \(shortResolutionLabel(fbService.resolution))")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.white.opacity(0.78))
                                .lineLimit(1)
                        } else {
                            Text("Chọn Fanpage / Nick")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)

                            Text("Đã đăng nhập Facebook")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.orange.opacity(0.95))
                                .lineLimit(1)
                        }
                    } else if let profile = profileStore.selectedProfile {
                        Text(profile.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        Text("\(profile.channelType.displayName) • \(shortResolutionLabel(profile.resolution))")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white.opacity(0.78))
                            .lineLimit(1)
                    } else {
                        Text("Đăng nhập Facebook")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        Text("Chọn kênh hoặc Stream Key")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.orange.opacity(0.95))
                            .lineLimit(1)
                    }
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
        }
        .disabled(isStreamActiveOrConnecting)
        .opacity(isStreamActiveOrConnecting ? 0.72 : 1.0)
    }

    private func hudIconButton(
        systemName: String,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(isActive ? .black : .white)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(isActive ? Color.white : Color.black.opacity(0.42))
                )
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.22), lineWidth: 1)
                )
        }
        .accessibilityLabel(label)
    }

    // MARK: - Status & Thermal Banners

    @ViewBuilder
    private var statusAndThermalBanners: some View {
        VStack(spacing: 8) {
            switch streamManager.state {
            case .idle:
                EmptyView()

            case .connecting:
                HStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(0.8)
                    Text("Đang kết nối tới Facebook Live...")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.85), in: Capsule())

            case .live:
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 7, height: 7)
                            .opacity(liveDotPulse ? 0.35 : 1.0)
                        Text("LIVE")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.red, in: Capsule())

                    Text(formattedDuration(streamManager.liveDurationSeconds))
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)

                    Divider()
                        .frame(height: 12)
                        .background(Color.white.opacity(0.35))

                    HStack(spacing: 4) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.green)
                        Text("\(streamManager.currentBitrateKbps) kbps")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                    }
                }
                .padding(.leading, 5)
                .padding(.trailing, 12)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.58), in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            case .reconnecting(let attempt):
                HStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(0.8)
                    Text("Mất kết nối • Đang thử lại (lần \(attempt))...")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.9), in: Capsule())

            case .error(let message):
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(.yellow)
                    Text(message)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            }

            if let thermalWarning = streamManager.thermalWarning {
                HStack(spacing: 8) {
                    Image(systemName: "thermometer.sun.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.yellow)
                    Text(thermalWarning)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.82), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.yellow.opacity(0.45), lineWidth: 1)
                )
            }
        }
    }

    // MARK: - Bottom Controls

    private var bottomControls: some View {
        VStack(spacing: 18) {
            presetChipsBar

            HStack(alignment: .center, spacing: 0) {
                // Left: Channel Manager button
                bottomSideButton(
                    icon: "antenna.radiowaves.left.and.right",
                    title: "Kênh Live",
                    badgeDot: !hasValidSelectedProfile
                ) {
                    triggerImpact(.light)
                    showChannelSheet = true
                }
                .disabled(isStreamActiveOrConnecting)
                .opacity(isStreamActiveOrConnecting ? 0.45 : 1.0)
                .frame(maxWidth: .infinity)

                // Center: Main Go Live / Stop button
                goLiveButton
                    .frame(maxWidth: .infinity)

                // Right: Filter Sliders button
                bottomSideButton(
                    icon: "slider.horizontal.3",
                    title: "Làm đẹp",
                    badgeDot: presetStore.selectedPreset == nil
                ) {
                    triggerImpact(.light)
                    showFilterSheet = true
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20)
        }
    }

    private var presetChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BeautyPreset.allCases) { preset in
                    let isSelected = presetStore.selectedPreset == preset
                    Button {
                        triggerImpact(.light)
                        withAnimation(.easeInOut(duration: 0.18)) {
                            presetStore.apply(preset: preset)
                        }
                    } label: {
                        Text(preset.displayName)
                            .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                            .foregroundColor(isSelected ? .black : .white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                Capsule()
                                    .fill(isSelected ? Color.white : Color.black.opacity(0.45))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected ? Color.white : Color.white.opacity(0.24),
                                        lineWidth: 1
                                    )
                            )
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var goLiveButton: some View {
        VStack(spacing: 6) {
            Button {
                handleLiveButtonTap()
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 4)
                        .frame(width: 76, height: 76)

                    if isCreatingFacebookLive {
                        Circle()
                            .fill(Color.red.opacity(0.85))
                            .frame(width: 62, height: 62)
                            .overlay(
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            )
                    } else {
                        switch streamManager.state {
                        case .live:
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.red)
                                .frame(width: 30, height: 30)

                        case .connecting, .reconnecting:
                            Circle()
                                .fill(Color.red.opacity(0.85))
                                .frame(width: 62, height: 62)
                                .overlay(
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                                )

                        case .idle, .error:
                            Circle()
                                .fill(Color.red)
                                .frame(width: 62, height: 62)
                        }
                    }
                }
            }
            .accessibilityLabel(liveButtonTitle)

            Text(liveButtonTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
        }
    }

    private func bottomSideButton(
        icon: String,
        title: String,
        badgeDot: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 50, height: 50)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.22), lineWidth: 1)
                        )

                    if badgeDot {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 10, height: 10)
                            .offset(x: 1, y: -1)
                    }
                }

                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
            }
        }
    }

    // MARK: - Actions & Helpers

    private var isStreamActiveOrConnecting: Bool {
        if isCreatingFacebookLive {
            return true
        }
        switch streamManager.state {
        case .connecting, .live, .reconnecting:
            return true
        case .idle, .error:
            return false
        }
    }

    private var hasValidSelectedProfile: Bool {
        if fbService.isLoggedIn {
            return fbService.selectedTarget != nil
        }
        guard let profile = profileStore.selectedProfile else { return false }
        return !profile.streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var channelIconName: String {
        if fbService.isLoggedIn, let target = fbService.selectedTarget {
            return target.isPage ? "flag.fill" : "person.fill"
        }
        guard let type = profileStore.selectedProfile?.channelType else {
            return "antenna.radiowaves.left.and.right"
        }
        switch type {
        case .fanpage:
            return "flag.fill"
        case .personal:
            return "person.fill"
        }
    }

    private var liveButtonTitle: String {
        if isCreatingFacebookLive {
            return "Đang tạo Live"
        }
        switch streamManager.state {
        case .idle, .error:
            return "Phát Live"
        case .connecting:
            return "Đang kết nối"
        case .reconnecting:
            return "Đang nối lại"
        case .live:
            return "Dừng Live"
        }
    }

    private func handleLiveButtonTap() {
        guard !isCreatingFacebookLive else { return }

        switch streamManager.state {
        case .live:
            showStopConfirmAlert = true
        case .connecting, .reconnecting:
            triggerImpact(.medium)
            streamManager.stopStream()
            Task {
                await fbService.endActiveLiveVideo()
            }
        case .idle, .error:
            if fbService.isLoggedIn, let target = fbService.selectedTarget {
                triggerImpact(.heavy)
                isCreatingFacebookLive = true
                Task { @MainActor in
                    defer { isCreatingFacebookLive = false }
                    do {
                        let live = try await fbService.createLiveVideo()
                        let profile = StreamProfile(
                            name: target.name,
                            channelType: target.isPage ? .fanpage : .personal,
                            rtmpURL: live.rtmpURL,
                            streamKey: live.streamKey,
                            resolution: fbService.resolution
                        )
                        streamManager.startStream(profile: profile)
                    } catch {
                        triggerNotification(.error)
                        fbLiveErrorMessage = error.localizedDescription
                    }
                }
                return
            }

            guard let profile = profileStore.selectedProfile,
                  !profile.streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                triggerNotification(.warning)
                showMissingProfileAlert = true
                return
            }
            triggerImpact(.heavy)
            streamManager.startStream(profile: profile)
        }
    }

    private func triggerFocusReticle(at point: CGPoint, in containerSize: CGSize) {
        let displayPoint: CGPoint
        if point.x >= 0, point.x <= 1, point.y >= 0, point.y <= 1 {
            displayPoint = CGPoint(x: point.x * containerSize.width, y: point.y * containerSize.height)
        } else {
            displayPoint = point
        }

        focusDismissTask?.cancel()
        focusPoint = displayPoint
        focusScale = 1.25
        focusOpacity = 1.0

        withAnimation(.easeOut(duration: 0.2)) {
            focusScale = 1.0
        }

        focusDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                focusOpacity = 0
            }
        }
    }

    private func showMirrorToast(isMirrored: Bool) {
        mirrorHintTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            mirrorHintMessage = isMirrored
                ? "Bật gương xem trước • Live luôn đúng chiều chữ"
                : "Tắt gương xem trước • Live luôn đúng chiều chữ"
        }
        mirrorHintTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                mirrorHintMessage = nil
            }
        }
    }

    private func formattedDuration(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }

    private func shortResolutionLabel(_ resolution: StreamResolution) -> String {
        switch resolution {
        case .hd720:
            return "720p"
        case .fhd1080:
            return "1080p"
        }
    }

    private func triggerImpact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }

    private func triggerNotification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(type)
    }
}

private struct FocusReticleView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .stroke(Color.yellow, lineWidth: 1.8)
            .frame(width: 68, height: 68)
            .overlay(
                Circle()
                    .fill(Color.yellow.opacity(0.7))
                    .frame(width: 5, height: 5)
            )
            .shadow(color: .black.opacity(0.45), radius: 3)
    }
}
