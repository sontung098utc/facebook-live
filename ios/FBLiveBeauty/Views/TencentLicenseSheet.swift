import SwiftUI
import UIKit

public struct TencentLicenseSheet: View {
    @ObservedObject private var licenseStore: TencentLicenseStore
    @Environment(\.dismiss) private var dismiss

    @State private var copiedBundleID = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var isGuideExpanded = false
    @State private var pasteAlertMessage: String?

    @MainActor
    public init(licenseStore: TencentLicenseStore = .shared) {
        self.licenseStore = licenseStore
    }

    public var body: some View {
        NavigationStack {
            Form {
                statusSection
                bundleIDSection
                credentialsSection
                trialGuideSection
            }
            .navigationTitle("Tencent Beauty AR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") {
                        dismiss()
                    }
                }
            }
            .alert("Thông báo", isPresented: Binding(
                get: { pasteAlertMessage != nil },
                set: { if !$0 { pasteAlertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(pasteAlertMessage ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Sections

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                statusIcon

                VStack(alignment: .leading, spacing: 3) {
                    Text(statusTitle)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(statusTitleColor)

                    Text(statusSubtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Trạng thái kích hoạt")
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch licenseStore.status {
        case .notConfigured:
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.orange)
                .frame(width: 34, height: 34)
                .background(Color.orange.opacity(0.16), in: Circle())

        case .validating:
            ProgressView()
                .frame(width: 34, height: 34)

        case .active:
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundColor(.green)
                .frame(width: 34, height: 34)
                .background(Color.green.opacity(0.16), in: Circle())

        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.red)
                .frame(width: 34, height: 34)
                .background(Color.red.opacity(0.16), in: Circle())
        }
    }

    private var statusTitle: String {
        switch licenseStore.status {
        case .notConfigured:
            return "Chưa kích hoạt Tencent Beauty AR"
        case .validating:
            return "Đang kiểm tra…"
        case .active:
            return "Đã kích hoạt chuẩn TikTok!"
        case .failed(let errorMessage):
            return "Lỗi: \(errorMessage)"
        }
    }

    private var statusTitleColor: Color {
        switch licenseStore.status {
        case .notConfigured:
            return .orange
        case .validating:
            return .primary
        case .active:
            return .green
        case .failed:
            return .red
        }
    }

    private var statusSubtitle: String {
        switch licenseStore.status {
        case .notConfigured:
            return "Nhập License URL & Key bên dưới để bật bộ lọc làm đẹp 3D AI (Mịn da, Trắng da, V-line, To mắt, Son môi tự nhiên)."
        case .validating:
            return "Đang xác thực Bundle ID và License với máy chủ Tencent Cloud..."
        case .active:
            return "Hiệu ứng làm đẹp 3D chuẩn TikTok đã sẵn sàng cho camera và luồng Facebook Live."
        case .failed:
            return "Kiểm tra lại Bundle ID, License URL, License Key và kết nối mạng rồi thử lại."
        }
    }

    private var bundleIDSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(licenseStore.currentBundleID)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .textSelection(.enabled)
                        .lineLimit(2)

                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                Button {
                    copyBundleID()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copiedBundleID ? "checkmark.circle.fill" : "doc.on.doc.fill")
                        Text(copiedBundleID ? "Đã sao chép Bundle ID" : "Sao chép Bundle ID")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(copiedBundleID ? .green : .blue)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.orange)
                        .padding(.top, 2)

                    Text("Nhập chính xác Bundle ID này khi đăng ký Trial trên Tencent Cloud TRTC (Sideloadly có thể tự đổi Bundle ID khi ký app).")
                        .font(.caption)
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Bundle ID thực tế của ADDP Live")
        }
    }

    private var credentialsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("License URL")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button {
                        pasteInto(\.licenseURL, label: "License URL")
                    } label: {
                        Label("Dán", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }

                TextField("https://license.vod2.myqcloud.com/...", text: $licenseStore.licenseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.caption.monospaced())
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("License Key")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button {
                        pasteInto(\.licenseKey, label: "License Key")
                    } label: {
                        Label("Dán", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }

                TextField("Dán License Key tại đây", text: $licenseStore.licenseKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption.monospaced())
            }
            .padding(.vertical, 2)

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                licenseStore.validateAndActivate()
            } label: {
                HStack(spacing: 8) {
                    if licenseStore.status == .validating {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                    Text("Kích hoạt Tencent Beauty AR")
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.pink)
            .disabled(!canActivate)

            if licenseStore.status.isActive || !licenseStore.licenseURL.isEmpty || !licenseStore.licenseKey.isEmpty {
                Button(role: .destructive) {
                    licenseStore.clearLicense()
                } label: {
                    Text("Xóa License đã lưu")
                        .frame(maxWidth: .infinity)
                }
            }
        } header: {
            Text("Cấu hình License (không cần build lại app)")
        } footer: {
            Text("Khi gia hạn gói Trial 14/28 ngày hoặc nâng cấp gói trả phí, chỉ cần dán URL/Key mới tại đây là kích hoạt ngay.")
        }
    }

    private var trialGuideSection: some View {
        Section {
            DisclosureGroup(isExpanded: $isGuideExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    guideStep(
                        number: "1",
                        title: "Mở Tencent Cloud Console (TRTC / Beauty AR)",
                        detail: "Đăng nhập console.cloud.tencent.com → tìm dịch vụ \"Tencent Effect / Beauty AR\" (hoặc TRTC → Beauty AR)."
                    )

                    guideStep(
                        number: "2",
                        title: "Tạo License Trial gói S1-07 (Miễn phí 14 ngày)",
                        detail: "Vào mục \"License Management\" → chọn \"Create Trial License\" → chọn gói S1-07 (dùng thử miễn phí 14 ngày, có thể gia hạn lên 28 ngày)."
                    )

                    guideStep(
                        number: "3",
                        title: "Dán chính xác Bundle ID ở mục trên",
                        detail: "Bấm nút \"Sao chép Bundle ID\" ở trên và dán đúng từng ký tự vào trường iOS Bundle ID khi tạo License."
                    )

                    guideStep(
                        number: "4",
                        title: "Sao chép License URL & License Key vào app",
                        detail: "Mở chi tiết License vừa tạo, sao chép License URL và License Key dán vào 2 ô trên rồi nhấn \"Kích hoạt Tencent Beauty AR\"."
                    )
                }
                .padding(.vertical, 8)
            } label: {
                Label {
                    Text("Cách lấy License Trial S1-07 miễn phí (14–28 ngày)")
                        .font(.subheadline.weight(.semibold))
                } icon: {
                    Image(systemName: "questionmark.circle.fill")
                        .foregroundColor(.blue)
                }
            }
        } header: {
            Text("Hướng dẫn nhanh")
        }
    }

    private func guideStep(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.bold())
                .foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(Color.pink, in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    private var canActivate: Bool {
        guard licenseStore.status != .validating else { return false }
        return !licenseStore.licenseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !licenseStore.licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func copyBundleID() {
        UIPasteboard.general.string = licenseStore.currentBundleID
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        copyResetTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) {
            copiedBundleID = true
        }
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                copiedBundleID = false
            }
        }
    }

    private func pasteInto(_ keyPath: ReferenceWritableKeyPath<TencentLicenseStore, String>, label: String) {
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            pasteAlertMessage = "Clipboard hiện đang trống, không thể dán \(label)."
            return
        }
        licenseStore[keyPath: keyPath] = text
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
