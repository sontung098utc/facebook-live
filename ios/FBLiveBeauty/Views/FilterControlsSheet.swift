import SwiftUI
import UIKit

public struct FilterControlsSheet: View {
    @ObservedObject private var presetStore: PresetStore
    @Environment(\.dismiss) private var dismiss

    @State private var showSavedToast = false
    @State private var toastDismissTask: Task<Void, Never>?

    public init(presetStore: PresetStore) {
        self.presetStore = presetStore
    }

    public var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 14) {
                headerBar

                presetPillsRow

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 12) {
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

                        filterSliderRow(
                            title: "Tô son",
                            value: binding(for: \.lipTint),
                            range: 0.0...1.0,
                            formattedValue: "\(Int((presetStore.currentSettings.lipTint * 100).rounded()))%"
                        )

                        lipColorSwatchesRow
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }

                actionButtonsBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            .padding(.top, 14)

            if showSavedToast {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("Đã lưu làm bộ lọc mặc định")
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
        .presentationDetents([.height(430), .medium, .large])
        .presentationDragIndicator(.visible)
        .modifier(TranslucentLiveSheetModifier())
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.pink)
                Text("Bộ lọc làm đẹp")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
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

    private var lipColorSwatchesRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Màu son")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.78))

            HStack(spacing: 12) {
                ForEach(LipColor.allCases) { lip in
                    let isSelected = presetStore.currentSettings.lipColor == lip
                    let swatchColor = Color(
                        red: Double(lip.rgb.r),
                        green: Double(lip.rgb.g),
                        blue: Double(lip.rgb.b)
                    )

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeInOut(duration: 0.16)) {
                            presetStore.currentSettings.lipColor = lip
                            if presetStore.currentSettings.lipTint < 0.01 {
                                presetStore.currentSettings.lipTint = 0.25
                            }
                        }
                    } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                Circle()
                                    .fill(swatchColor)
                                    .frame(width: 28, height: 28)

                                if isSelected {
                                    Circle()
                                        .stroke(Color.white, lineWidth: 2.2)
                                        .frame(width: 35, height: 35)
                                } else {
                                    Circle()
                                        .stroke(Color.white.opacity(0.25), lineWidth: 1)
                                        .frame(width: 28, height: 28)
                                }
                            }
                            .frame(width: 36, height: 36)

                            Text(lip.displayName)
                                .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                .foregroundColor(isSelected ? .white : .white.opacity(0.75))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Màu son \(lip.displayName)")
                }
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 4)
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
                triggerSavedToast()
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

    private func signedDecimal(_ value: Float) -> String {
        if abs(value) < 0.005 {
            return "0.00"
        }
        return String(format: "%+.2f", value)
    }

    private func triggerSavedToast() {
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
