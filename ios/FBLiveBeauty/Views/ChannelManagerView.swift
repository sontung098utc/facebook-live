import SwiftUI
import UIKit

public struct ChannelManagerView: View {
    private enum ConnectionTab: String, CaseIterable, Identifiable {
        case facebookLogin
        case manualKey

        var id: String { rawValue }

        var title: String {
            switch self {
            case .facebookLogin:
                return "Đăng nhập Facebook"
            case .manualKey:
                return "Stream Key thủ công"
            }
        }
    }

    @ObservedObject private var profileStore: ProfileStore
    @ObservedObject private var fbService: FacebookLiveService
    @Environment(\.dismiss) private var dismiss

    private enum EditorMode: Identifiable {
        case add
        case edit(StreamProfile)

        var id: String {
            switch self {
            case .add:
                return "add"
            case .edit(let profile):
                return profile.id.uuidString
            }
        }
    }

    @State private var selectedTab: ConnectionTab = .facebookLogin
    @State private var editorMode: EditorMode?
    @State private var isGuideExpanded = false

    public init(profileStore: ProfileStore, fbService: FacebookLiveService) {
        self.profileStore = profileStore
        self.fbService = fbService
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Phương thức kết nối", selection: $selectedTab) {
                    ForEach(ConnectionTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if selectedTab == .facebookLogin {
                    FacebookLoginView(fbService: fbService)
                } else {
                    List {
                        channelsSection
                        streamKeyGuideSection
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Kênh Facebook Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") {
                        dismiss()
                    }
                }
                if selectedTab == .manualKey {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            editorMode = .add
                        } label: {
                            Label("Thêm kênh", systemImage: "plus")
                        }
                    }
                }
            }
            .sheet(item: $editorMode) { mode in
                switch mode {
                case .add:
                    ChannelEditorSheet(
                        existingProfile: nil,
                        onSave: { savedProfile in
                            profileStore.add(savedProfile)
                            profileStore.selectedProfileID = savedProfile.id
                        }
                    )
                case .edit(let profile):
                    ChannelEditorSheet(
                        existingProfile: profile,
                        onSave: { savedProfile in
                            profileStore.update(savedProfile)
                        }
                    )
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Sections

    private var channelsSection: some View {
        Section {
            if profileStore.profiles.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary)

                    Text("Chưa có kênh Facebook nào")
                        .font(.headline)

                    Text("Thêm Fanpage hoặc Nick cá nhân với Stream Key cố định để phát Live chỉ với 1 chạm.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)

                    Button {
                        editorMode = .add
                    } label: {
                        Label("Thêm kênh đầu tiên", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                ForEach(profileStore.profiles) { profile in
                    channelRow(profile)
                }
                .onDelete { offsets in
                    profileStore.delete(at: offsets)
                }
            }
        } header: {
            Text("Danh sách kênh đã lưu")
        } footer: {
            if !profileStore.profiles.isEmpty {
                Text("Chạm vào một kênh để chọn phát Live. Vuốt sang trái để xóa kênh.")
            }
        }
    }

    private func channelRow(_ profile: StreamProfile) -> some View {
        let isSelected = profileStore.selectedProfileID == profile.id

        return HStack(spacing: 12) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                profileStore.selectedProfileID = profile.id
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(isSelected ? .green : .secondary)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.body.weight(.semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)

                            Text(profile.channelType.displayName)
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(profile.channelType == .fanpage ? .blue : .purple)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (profile.channelType == .fanpage ? Color.blue : Color.purple)
                                        .opacity(0.18),
                                    in: Capsule()
                                )
                        }

                        HStack(spacing: 8) {
                            Text(profile.resolution.displayName)
                                .font(.caption)
                                .foregroundColor(.secondary)

                            Text("•")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            Text(maskedStreamKey(profile.streamKey))
                                .font(.caption.monospaced())
                                .foregroundColor(
                                    profile.streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? .orange
                                        : .secondary
                                )
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                editorMode = .edit(profile)
            } label: {
                Image(systemName: "pencil.circle.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chỉnh sửa \(profile.name)")
        }
        .padding(.vertical, 4)
    }

    private var streamKeyGuideSection: some View {
        Section {
            DisclosureGroup(isExpanded: $isGuideExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    guideStep(
                        number: "1",
                        title: "Mở Facebook Live Producer trên máy tính",
                        detail: "Vào Fanpage hoặc Trang cá nhân bằng trình duyệt (Chrome/Safari) → chọn \"Video trực tiếp\" → nhấn \"Phát trực tiếp\"."
                    )

                    guideStep(
                        number: "2",
                        title: "Bật Khóa luồng cố định (Persistent Stream Key)",
                        detail: "Chọn nguồn video là \"Phần mềm phát trực tiếp\" → mở \"Cài đặt nâng cao\" → bật \"Khóa luồng cố định\" để dùng lâu dài cho mọi buổi live."
                    )

                    guideStep(
                        number: "3",
                        title: "Sao chép & dán vào ADDP Live",
                        detail: "Nhấn \"Sao chép\" mục Khóa luồng (Stream Key), gửi sang iPhone rồi bấm nút \"Dán từ Clipboard\" khi thêm kênh mới trong ADDP Live."
                    )
                }
                .padding(.vertical, 8)
            } label: {
                Label {
                    Text("Cách lấy Stream Key cố định trên Facebook (Fanpage & Nick cá nhân)")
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
                .background(Color.blue, in: Circle())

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

    private func maskedStreamKey(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Chưa có Stream Key" }
        if trimmed.count <= 10 {
            return String(repeating: "•", count: trimmed.count)
        }
        let prefix = trimmed.prefix(5)
        let suffix = trimmed.suffix(4)
        return "\(prefix)••••\(suffix)"
    }
}

// MARK: - Add / Edit Channel Form

private struct ChannelEditorSheet: View {
    private static let defaultFacebookRTMPS = "rtmps://live-api-s.facebook.com:443/rtmp/"

    let existingProfile: StreamProfile?
    let onSave: (StreamProfile) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var channelType: ChannelType
    @State private var streamKey: String
    @State private var resolution: StreamResolution
    @State private var rtmpURL: String
    @State private var showStreamKeyPlain = false
    @State private var showAdvancedURL = false
    @State private var pasteFeedbackMessage: String?

    init(existingProfile: StreamProfile?, onSave: @escaping (StreamProfile) -> Void) {
        self.existingProfile = existingProfile
        self.onSave = onSave
        _name = State(initialValue: existingProfile?.name ?? "")
        _channelType = State(initialValue: existingProfile?.channelType ?? .fanpage)
        _streamKey = State(initialValue: existingProfile?.streamKey ?? "")
        _resolution = State(initialValue: existingProfile?.resolution ?? .fhd1080)
        _rtmpURL = State(initialValue: existingProfile?.rtmpURL ?? Self.defaultFacebookRTMPS)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Thông tin kênh") {
                    TextField("Tên kênh (VD: Fanpage Shop Áo Dài)", text: $name)
                        .textInputAutocapitalization(.words)

                    Picker("Loại kênh", selection: $channelType) {
                        ForEach(ChannelType.allCases) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    HStack(spacing: 8) {
                        if showStreamKeyPlain {
                            TextField("Dán Stream Key Facebook tại đây", text: $streamKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.subheadline.monospaced())
                        } else {
                            SecureField("Dán Stream Key Facebook tại đây", text: $streamKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.subheadline.monospaced())
                        }

                        Button {
                            showStreamKeyPlain.toggle()
                        } label: {
                            Image(systemName: showStreamKeyPlain ? "eye.slash" : "eye")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showStreamKeyPlain ? "Ẩn Stream Key" : "Hiện Stream Key")
                    }

                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label("Dán từ Clipboard", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.semibold))
                    }

                    if let pasteFeedbackMessage {
                        Text(pasteFeedbackMessage)
                            .font(.caption)
                            .foregroundColor(.green)
                    }
                } header: {
                    Text("Khóa luồng (Stream Key)")
                } footer: {
                    Text("Nên dùng Khóa luồng cố định (Persistent Stream Key) để không phải dán lại mỗi lần phát.")
                }

                Section("Chất lượng phát trực tiếp") {
                    Picker("Độ phân giải", selection: $resolution) {
                        ForEach(StreamResolution.allCases) { res in
                            Text(res.displayName).tag(res)
                        }
                    }
                }

                Section {
                    DisclosureGroup("Cài đặt nâng cao (URL RTMPS)", isExpanded: $showAdvancedURL) {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("rtmps://live-api-s.facebook.com:443/rtmp/", text: $rtmpURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .font(.caption.monospaced())

                            Button("Khôi phục URL mặc định Facebook") {
                                rtmpURL = Self.defaultFacebookRTMPS
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle(existingProfile == nil ? "Thêm kênh mới" : "Sửa thông tin kênh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        saveChannel()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !rtmpURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func pasteFromClipboard() {
        guard let clipboardText = UIPasteboard.general.string?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !clipboardText.isEmpty else {
            pasteFeedbackMessage = "Clipboard hiện đang trống."
            return
        }
        streamKey = clipboardText
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        pasteFeedbackMessage = "Đã dán Stream Key từ Clipboard."
    }

    private func saveChannel() {
        let trimmedURL = rtmpURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = StreamProfile(
            id: existingProfile?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            channelType: channelType,
            rtmpURL: trimmedURL.isEmpty ? Self.defaultFacebookRTMPS : trimmedURL,
            streamKey: streamKey.trimmingCharacters(in: .whitespacesAndNewlines),
            resolution: resolution
        )
        onSave(profile)
        dismiss()
    }
}
