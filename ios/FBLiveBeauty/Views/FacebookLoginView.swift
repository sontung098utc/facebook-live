import SwiftUI
import UIKit
import WebKit

public struct FacebookLoginView: View {
    private struct OAuthSheetItem: Identifiable {
        let id = UUID()
        let url: URL
    }

    @ObservedObject private var fbService: FacebookLiveService

    @State private var manualToken: String = ""
    @State private var showManualTokenSection = false
    @State private var showAppIDGuide = false
    @State private var copiedRedirectURI = false
    @State private var copyTask: Task<Void, Never>?
    @State private var oauthSheetItem: OAuthSheetItem?

    private let facebookBlue = Color(red: 0.09, green: 0.47, blue: 0.95)
    private var redirectURI: String { FacebookLiveService.oauthRedirectURI }

    public init(fbService: FacebookLiveService) {
        self.fbService = fbService
    }

    public var body: some View {
        List {
            if let errorMessage = fbService.errorMessage, !errorMessage.isEmpty {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                            .padding(.top, 2)

                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 4)

                        Button {
                            fbService.errorMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }

            if fbService.isLoggedIn {
                connectedAccountSection
                targetsSection
                liveSessionMetadataSection
            } else {
                directLoginSection
                manualTokenFallbackSection
                metaAppSetupGuideSection
            }
        }
        .listStyle(.insetGrouped)
        .sheet(item: $oauthSheetItem) { item in
            FacebookOAuthSheet(url: item.url) { callbackURL in
                oauthSheetItem = nil
                Task {
                    _ = await fbService.handleOAuthCallbackURL(callbackURL)
                }
            }
        }
    }

    // MARK: - Logged-In Sections

    private var connectedAccountSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(facebookBlue)

                VStack(alignment: .leading, spacing: 2) {
                    Text(fbService.userName ?? "Tài khoản Facebook")
                        .font(.body.weight(.semibold))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                        Text("Đã kết nối Facebook Live")
                            .font(.caption)
                            .foregroundColor(.green)
                    }
                }

                Spacer()
            }
            .padding(.vertical, 2)

            HStack(spacing: 12) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task {
                        await fbService.fetchTargets()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if fbService.isLoading {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Làm mới danh sách")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(fbService.isLoading)

                Button(role: .destructive) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    fbService.logout()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                        Text("Đăng xuất")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } header: {
            Text("Tài khoản Facebook")
        }
    }

    private var targetsSection: some View {
        Section {
            if fbService.targets.isEmpty {
                VStack(spacing: 10) {
                    Text("Chưa tìm thấy Fanpage hoặc Nick cá nhân")
                        .font(.subheadline.weight(.semibold))
                    Text("Nhấn \"Làm mới danh sách\" để tải lại danh sách kênh Facebook của bạn.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ForEach(fbService.targets) { target in
                    let isSelected = fbService.selectedTarget?.id == target.id
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        fbService.selectedTargetID = target.id
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22))
                                .foregroundColor(isSelected ? .green : .secondary)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(target.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)

                                Text(target.isPage ? "Fanpage" : "Nick cá nhân")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(target.isPage ? facebookBlue : .purple)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        (target.isPage ? facebookBlue : Color.purple).opacity(0.18),
                                        in: Capsule()
                                    )
                            }

                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Chọn nơi phát trực tiếp")
        } footer: {
            Text("Chọn Fanpage hoặc Nick cá nhân muốn phát. Bấm nút đỏ Phát Live ở màn hình chính để lên sóng ngay.")
        }
    }

    private var liveSessionMetadataSection: some View {
        Section {
            TextField("Tiêu đề phiên Live (tùy chọn)", text: $fbService.liveTitle)

            TextField("Mô tả phiên Live (tùy chọn)", text: $fbService.liveDescription, axis: .vertical)
                .lineLimit(2...4)

            if let target = fbService.selectedTarget, !target.isPage {
                Picker("Quyền riêng tư", selection: $fbService.privacy) {
                    ForEach(LivePrivacy.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
            }

            Picker("Độ phân giải", selection: $fbService.resolution) {
                ForEach(StreamResolution.allCases) { res in
                    Text(res.displayName).tag(res)
                }
            }
        } header: {
            Text("Cài đặt phiên Live 1 chạm")
        } footer: {
            Text("ADDP Live sẽ tự động tạo phiên Live Video trên Facebook khi bạn bấm nút Phát Live.")
        }
    }

    // MARK: - Logged-Out Sections

    private var directLoginSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Facebook App ID")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button {
                        if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !text.isEmpty {
                            fbService.appID = text
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    } label: {
                        Label("Dán", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }

                TextField("VD: 123456789012345", text: $fbService.appID)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline.monospaced())
            }
            .padding(.vertical, 2)

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                fbService.errorMessage = nil
                if let url = fbService.buildOAuthURL() {
                    oauthSheetItem = OAuthSheetItem(url: url)
                } else {
                    fbService.errorMessage = "Vui lòng nhập Facebook App ID hợp lệ."
                }
            } label: {
                HStack(spacing: 8) {
                    if fbService.isLoading {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                    }
                    Text("Đăng nhập bằng Facebook")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    canTapFacebookLogin ? facebookBlue : facebookBlue.opacity(0.45),
                    in: RoundedRectangle(cornerRadius: 10)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canTapFacebookLogin)
            .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
        } header: {
            Text("Đăng nhập trực tiếp (Khuyên dùng)")
        } footer: {
            Text("Đăng nhập một lần để chọn Fanpage / Nick cá nhân và phát Live 1 chạm không cần copy Stream Key.")
        }
    }

    private var manualTokenFallbackSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showManualTokenSection) {
                VStack(alignment: .leading, spacing: 10) {
                    SecureField("Dán User Access Token từ Graph API Explorer", text: $manualToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.caption.monospaced())

                    HStack(spacing: 10) {
                        Button {
                            if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !text.isEmpty {
                                manualToken = text
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        } label: {
                            Label("Dán Token", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            let token = manualToken.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !token.isEmpty else { return }
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            Task {
                                await fbService.loginWithManualToken(token)
                            }
                        } label: {
                            Text("Kết nối ngay")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(facebookBlue)
                        .disabled(manualToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || fbService.isLoading)
                    }
                }
                .padding(.vertical, 6)
            } label: {
                Label {
                    Text("Hoặc dán Access Token (Graph API Explorer)")
                        .font(.subheadline.weight(.medium))
                } icon: {
                    Image(systemName: "key.fill")
                        .foregroundColor(.orange)
                }
            }
        }
    }

    private var metaAppSetupGuideSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showAppIDGuide) {
                VStack(alignment: .leading, spacing: 12) {
                    guideStep(
                        number: "1",
                        title: "Tạo ứng dụng miễn phí trên Meta Developer",
                        detail: "Truy cập developers.facebook.com → My Apps → Create App (chọn loại Business hoặc Other) để lấy App ID miễn phí."
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        guideStep(
                            number: "2",
                            title: "Bật OAuth Redirect URI (HTTPS) cho ADDP Live",
                            detail: "Trong mục Facebook Login → Settings, thêm Valid OAuth Redirect URI chuẩn HTTPS của Facebook bên dưới:"
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            Text(redirectURI)
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundColor(.white)
                                .textSelection(.enabled)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

                            Button {
                                copyRedirectURI()
                            } label: {
                                Label(
                                    copiedRedirectURI ? "Đã sao chép Redirect URI" : "Sao chép Redirect URI",
                                    systemImage: copiedRedirectURI ? "checkmark" : "doc.on.doc"
                                )
                                .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .tint(copiedRedirectURI ? .green : .blue)
                        }
                        .padding(.leading, 32)
                    }

                    guideStep(
                        number: "3",
                        title: "Thêm nhân sự vào App Roles → Testers",
                        detail: "Vào App Roles → Roles → Testers, thêm nick Facebook của đội ngũ livestream (và bấm chấp nhận lời mời) để live ngay trên Fanpage & Nick cá nhân mà không cần chờ Meta xét duyệt."
                    )

                    guideStep(
                        number: "4",
                        title: "Dán App ID & Đăng nhập",
                        detail: "Sao chép App ID ở góc trên cùng Meta Developer Console, dán vào ô Facebook App ID ở trên rồi bấm \"Đăng nhập bằng Facebook\"."
                    )
                }
                .padding(.vertical, 8)
            } label: {
                Label {
                    Text("Cách tạo Facebook App ID miễn phí (4 bước)")
                        .font(.subheadline.weight(.semibold))
                } icon: {
                    Image(systemName: "questionmark.circle.fill")
                        .foregroundColor(.blue)
                }
            }
        } header: {
            Text("Hướng dẫn thiết lập lần đầu")
        }
    }

    private func guideStep(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.bold())
                .foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(facebookBlue, in: Circle())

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

    private var canTapFacebookLogin: Bool {
        !fbService.isLoading && !fbService.appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func copyRedirectURI() {
        UIPasteboard.general.string = redirectURI
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        copyTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            copiedRedirectURI = true
        }
        copyTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                copiedRedirectURI = false
            }
        }
    }
}

// MARK: - In-App Facebook OAuth WKWebView Sheet

private struct FacebookOAuthSheet: View {
    let url: URL
    let onCallbackURL: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ZStack {
                FacebookOAuthWebView(
                    url: url,
                    isLoading: $isLoading,
                    onCallbackURL: onCallbackURL
                )
                .ignoresSafeArea(edges: .bottom)

                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                            .scaleEffect(1.1)
                        Text("Đang tải trang đăng nhập Facebook…")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .navigationTitle("Đăng nhập Facebook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct FacebookOAuthWebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    let onCallbackURL: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onCallbackURL: onCallbackURL)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.onCallbackURL = onCallbackURL
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        var onCallbackURL: (URL) -> Void
        private var hasHandledCallback = false

        init(isLoading: Binding<Bool>, onCallbackURL: @escaping (URL) -> Void) {
            _isLoading = isLoading
            self.onCallbackURL = onCallbackURL
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let targetURL = navigationAction.request.url,
               targetURL.absoluteString.hasPrefix(FacebookLiveService.oauthRedirectURI) {
                decisionHandler(.cancel)
                if !hasHandledCallback {
                    hasHandledCallback = true
                    let callback = onCallbackURL
                    Task { @MainActor in
                        callback(targetURL)
                    }
                }
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                self.isLoading = true
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                self.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                self.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                self.isLoading = false
            }
        }
    }
}
