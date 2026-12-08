import SwiftUI
import UIKit

public struct FilterControlsSheet: View {
    private enum ControlTab: String, CaseIterable, Identifiable {
        case tencentAI
        case lighting

        var id: String { rawValue }

        var title: String {
            switch self {
            case .tencentAI:
                return "Beauty AI (TikTok)"
            case .lighting:
                return "Ánh sáng & Màu"
            }
        }
    }

    @ObservedObject private var presetStore: PresetStore
    @ObservedObject private var streamManager: LiveStreamManager
    @ObservedObject private var licenseStore: TencentLicenseStore
    @ObservedObject private var tencentEngine: TencentBeautyEngine
    private let onOpenLicense: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: ControlTab
    @State private var showSavedToast = false
    @State private var savedToastMessage = "Đã lưu làm bộ lọc mặc định"
    @State private var toastDismissTask: Task<Void, Never>?

    @MainActor
    public init(
        presetStore: PresetStore,
        streamManager: LiveStreamManager,
        licenseStore: TencentLicenseStore = .shared,
        tencentEngine: TencentBeautyEngine = .shared,
        onOpenLicense: (() -> Void)? = nil
    ) {
        self.presetStore = presetStore
        self.streamManager = streamManager
        self.licenseStore = licenseStore
        self.tencentEngine = tencentEngine
        self.onOpenLicense = onOpenLicense
        _activeTab = State(initialValue: licenseStore.status.isActive ? .tencentAI : .lighting)
    }

    public var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 12) {
                headerBar

                if licenseStore.status.isActive {
                    Picker("Chế độ", selection: $activeTab) {
                        ForEach(ControlTab.allCases) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                } else {
                    activateTrialBanner
                        .padding(.horizontal, 16)
                }

                if licenseStore.status.isActive && activeTab == .tencentAI {
                    tencentBeautyControls
                } else {
                    lightingAndFallbackControls
                }
            }
            .padding(.top, 14)

            if showSavedToast {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text(savedToastMessage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.85), in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.2), lineWidth: 1)
                )
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.height(440), .medium, .large])
        .presentationDragIndicator(.visible)
        .modifier(TranslucentLiveSheetModifier())
        .onChange(of: licenseStore.status) { newStatus in
            if newStatus.isActive {
                activeTab = .tencentAI
            } else {
                activeTab = .lighting
            }
        }
    }

    // MARK: - Header & Banner

    private var headerBar: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.pink)
                Text("Bộ lọc làm đẹp")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)

                if licenseStore.status.isActive {
                    Text("AI 3D")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green, in: Capsule())
                }
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.white.opacity(0.7))
            }
            .accessibilityLabel("Đóng")
        }
        .padding(.horizontal, 16)
    }

    private var activateTrialBanner: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if let onOpenLicense {
                onOpenLicense()
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.yellow)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Kích hoạt Beauty AI chuẩn TikTok")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Text("Nhập Trial License miễn phí (V-line, To mắt, Son môi tự nhiên)")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.82))
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                LinearGradient(
                    colors: [Color.pink.opacity(0.55), Color.purple.opacity(0.55)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.24), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tencent Beauty AI Controls (Active)

    private var tencentBeautyControls: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    tencentPresetChip(
                        title: "Chuẩn TikTok",
                        isSelected: tencentEngine.params == .tiktokDefault
                    ) {
                        tencentEngine.resetToDefault()
                    }

                    tencentPresetChip(
                        title: "Tự nhiên",
                        isSelected: tencentEngine.params == .natural
                    ) {
                        tencentEngine.updateParams(.natural)
                    }

                    tencentPresetChip(
                        title: "Tắt Beauty",
                        isSelected: tencentEngine.params == .zero
                    ) {
                        tencentEngine.resetToZero()
                    }
                }
                .padding(.horizontal, 16)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    cameraExposureSliderRow

                    filterSliderRow(
                        title: "Độ sắc nét",
                        value: tencentBinding(for: \.sharpen),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.sharpen.rounded()))"
                    )

                    filterSliderRow(
                        title: "Độ trong trẻo",
                        value: tencentBinding(for: \.clarity),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.clarity.rounded()))"
                    )

                    filterSliderRow(
                        title: "Mịn da",
                        value: tencentBinding(for: \.smooth),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.smooth.rounded()))"
                    )

                    filterSliderRow(
                        title: "Trắng da",
                        value: tencentBinding(for: \.whiten),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.whiten.rounded()))"
                    )

                    filterSliderRow(
                        title: "Hồng hào",
                        value: tencentBinding(for: \.ruddy),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.ruddy.rounded()))"
                    )

                    filterSliderRow(
                        title: "Bóp mặt V-line",
                        value: tencentBinding(for: \.slimFace),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.slimFace.rounded()))"
                    )

                    filterSliderRow(
                        title: "To mắt",
                        value: tencentBinding(for: \.bigEyes),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.bigEyes.rounded()))"
                    )

                    filterSliderRow(
                        title: "Nâng mũi",
                        value: tencentBinding(for: \.noseSlim),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.noseSlim.rounded()))"
                    )

                    filterSliderRow(
                        title: "Son môi tự nhiên",
                        value: tencentBinding(for: \.lipstick),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.lipstick.rounded()))"
                    )

                    filterSliderRow(
                        title: "Má hồng",
                        value: tencentBinding(for: \.blush),
                        range: 0...100,
                        formattedValue: "\(Int(tencentEngine.params.blush.rounded()))"
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }

            HStack(spacing: 12) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    tencentEngine.resetToZero()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Đặt lại gốc")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    tencentEngine.resetToDefault()
                    triggerSavedToast("Đã áp dụng cấu hình chuẩn TikTok")
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Mặc định TikTok")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.pink, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private func tencentPresetChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeInOut(duration: 0.16)) {
                action()
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                .foregroundColor(isSelected ? .black : .white)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.white : Color.white.opacity(0.14))
                )
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(isSelected ? 0 : 0.18), lineWidth: 1)
                )
        }
    }

    // MARK: - Basic Lighting & Fallback Controls

    private var lightingAndFallbackControls: some View {
        VStack(spacing: 12) {
            presetPillsRow

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    cameraExposureSliderRow

                    filterSliderRow(
                        title: "Độ sáng",
                        value: binding(for: \.exposure),
                        range: -1.0...1.5,
                        formattedValue: signedDecimal(presetStore.currentSettings.exposure)
                    )

                    filterSliderRow(
                        title: "Khử xỉn màu",
                        value: binding(for: \.warmth),
                        range: -1.0...1.0,
                        formattedValue: signedDecimal(presetStore.currentSettings.warmth)
                    )

                    filterSliderRow(
                        title: "Trong trẻo",
                        value: binding(for: \.contrast),
                        range: 0.8...1.4,
                        formattedValue: String(format: "%.2f", presetStore.currentSettings.contrast)
                    )

                    filterSliderRow(
                        title: "Tươi màu",
                        value: binding(for: \.vibrance),
                        range: -0.5...1.0,
                        formattedValue: signedDecimal(presetStore.currentSettings.vibrance)
                    )

                    if !licenseStore.status.isActive {
                        filterSliderRow(
                            title: "Mịn da tự nhiên",
                            value: binding(for: \.skinSmooth),
                            range: 0.0...1.0,
                            formattedValue: "\(Int((presetStore.currentSettings.skinSmooth * 100).rounded()))%"
                        )

                        filterSliderRow(
                            title: "Trắng da",
                            value: binding(for: \.skinWhiten),
                            range: 0.0...1.0,
                            formattedValue: "\(Int((presetStore.currentSettings.skinWhiten * 100).rounded()))%"
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }

            actionButtonsBar
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
    }

    private var presetPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BeautyPreset.allCases) { preset in
                    let isSelected = presetStore.selectedPreset == preset
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            presetStore.apply(preset: preset)
                        }
                    } label: {
                        Text(preset.displayName)
                            .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                            .foregroundColor(isSelected ? .black : .white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(isSelected ? Color.white : Color.white.opacity(0.14))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(isSelected ? 0 : 0.18), lineWidth: 1)
                            )
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var cameraExposureSliderRow: some View {
        filterSliderRow(
            title: "Sáng camera (EV)",
            value: Binding<Double>(
                get: { Double(streamManager.exposureBias) },
                set: { newValue in
                    streamManager.setExposureBias(Float(newValue))
                }
            ),
            range: -1.0...1.5,
            formattedValue: "\(signedDecimal(streamManager.exposureBias)) EV"
        )
    }

    private func filterSliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        formattedValue: String
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))

                Spacer()

                Text(formattedValue)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }

            Slider(value: value, in: range)
                .tint(.pink)
        }
    }

    private var actionButtonsBar: some View {
        HStack(spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                presetStore.resetToOriginal()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Đặt lại gốc")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            }

            Button {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                presetStore.saveAsDefault()
                triggerSavedToast("Đã lưu làm bộ lọc mặc định")
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Lưu mặc định")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.pink, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    // MARK: - Helpers

    private func binding(for keyPath: WritableKeyPath<BeautySettings, Float>) -> Binding<Double> {
        Binding<Double>(
            get: {
                Double(presetStore.currentSettings[keyPath: keyPath])
            },
            set: { newValue in
                presetStore.currentSettings[keyPath: keyPath] = Float(newValue)
                if presetStore.selectedPreset != nil {
                    presetStore.selectedPreset = nil
                }
            }
        )
    }

    private func tencentBinding(for keyPath: WritableKeyPath<TencentBeautyParams, Float>) -> Binding<Double> {
        Binding<Double>(
            get: {
                Double(tencentEngine.params[keyPath: keyPath])
            },
            set: { newValue in
                tencentEngine.params[keyPath: keyPath] = Float(newValue)
            }
        )
    }

    private func signedDecimal(_ value: Float) -> String {
        if abs(value) < 0.005 {
            return "0.00"
        }
        return String(format: "%+.2f", value)
    }

    private func triggerSavedToast(_ message: String) {
        savedToastMessage = message
        toastDismissTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            showSavedToast = true
        }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                showSavedToast = false
            }
        }
    }
}

private struct TranslucentLiveSheetModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationBackgroundInteraction(.enabled)
                .presentationBackground(Color.black.opacity(0.68))
        } else {
            content
                .background(Color.black.opacity(0.75).ignoresSafeArea())
        }
    }
}
