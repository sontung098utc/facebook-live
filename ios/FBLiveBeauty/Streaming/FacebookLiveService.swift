import AuthenticationServices
import Foundation
import SwiftUI
import UIKit

/// Quyền riêng tư phiên Live trên Nick cá nhân Facebook.
public enum LivePrivacy: String, CaseIterable, Identifiable, Codable {
    case everyone
    case allFriends
    case selfOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .everyone:
            return "Công khai"
        case .allFriends:
            return "Bạn bè"
        case .selfOnly:
            return "Chỉ mình tôi"
        }
    }

    public var graphValue: String {
        switch self {
        case .everyone:
            return "EVERYONE"
        case .allFriends:
            return "ALL_FRIENDS"
        case .selfOnly:
            return "SELF"
        }
    }
}

/// Một đích phát sóng Facebook (Fanpage hoặc Nick cá nhân) kèm Access Token tương ứng.
public struct FacebookTarget: Identifiable, Equatable, Codable {
    public let id: String
    public let name: String
    public let isPage: Bool
    public let accessToken: String

    public init(id: String, name: String, isPage: Bool, accessToken: String) {
        self.id = id
        self.name = name
        self.isPage = isPage
        self.accessToken = accessToken
    }
}

/// Phiên Facebook Live Video vừa được tạo qua Graph API v21.0.
public struct CreatedLiveVideo: Equatable {
    public let liveVideoID: String
    public let rtmpURL: String
    public let streamKey: String
    public let targetAccessToken: String

    public init(
        liveVideoID: String,
        rtmpURL: String,
        streamKey: String,
        targetAccessToken: String
    ) {
        self.liveVideoID = liveVideoID
        self.rtmpURL = rtmpURL
        self.streamKey = streamKey
        self.targetAccessToken = targetAccessToken
    }
}

/// Lỗi dịch vụ Facebook OAuth & Graph API Live Video.
public enum FacebookLiveError: LocalizedError {
    case missingAppID
    case missingAccessToken
    case noTargetSelected
    case invalidOAuthURL
    case oauthFailed(String)
    case graphAPIError(String)
    case invalidResponse
    case invalidStreamURL

    public var errorDescription: String? {
        switch self {
        case .missingAppID:
            return "Vui lòng nhập Facebook App ID trước khi đăng nhập."
        case .missingAccessToken:
            return "Vui lòng nhập Access Token Facebook hợp lệ."
        case .noTargetSelected:
            return "Vui lòng chọn Fanpage hoặc Nick cá nhân để phát Live."
        case .invalidOAuthURL:
            return "Không thể khởi tạo đường dẫn đăng nhập Facebook."
        case .oauthFailed(let message):
            return "Đăng nhập Facebook thất bại: \(message)"
        case .graphAPIError(let message):
            return "Lỗi Facebook Graph API: \(message)"
        case .invalidResponse:
            return "Phản hồi từ Facebook không hợp lệ. Vui lòng thử lại."
        case .invalidStreamURL:
            return "Facebook không trả về đường dẫn RTMPS hợp lệ."
        }
    }
}

/// Dịch vụ đăng nhập Facebook trực tiếp (OAuth qua ASWebAuthenticationSession) và tạo/kết thúc phiên Live Video qua Graph API v21.0.
@MainActor
public final class FacebookLiveService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    public static let oauthRedirectURI = "https://sontung098utc.github.io/facebook-live/fb-auth"
    public static let defaultAppID = "1605539564622054"

    private static let graphAPIVersion = "v21.0"
    private static let callbackScheme = "addplive"
    private static let oauthScopes = "public_profile,pages_show_list,pages_read_engagement,pages_manage_posts,publish_video"

    private enum StorageKey {
        static let appID = "addplive.fb.app_id.v1"
        static let userAccessToken = "addplive.fb.user_access_token.v1"
        static let userName = "addplive.fb.user_name.v1"
        static let targets = "addplive.fb.targets.v1"
        static let selectedTargetID = "addplive.fb.selected_target_id.v1"
        static let liveTitle = "addplive.fb.live_title.v1"
        static let liveDescription = "addplive.fb.live_description.v1"
        static let privacy = "addplive.fb.privacy.v1"
        static let resolution = "addplive.fb.resolution.v1"
    }

    @Published public var appID: String = FacebookLiveService.defaultAppID {
        didSet { userDefaults.set(appID, forKey: StorageKey.appID) }
    }

    @Published public var userAccessToken: String = "" {
        didSet { userDefaults.set(userAccessToken, forKey: StorageKey.userAccessToken) }
    }

    @Published public var isLoggedIn: Bool = false

    @Published public var userName: String? = nil {
        didSet {
            if let userName {
                userDefaults.set(userName, forKey: StorageKey.userName)
            } else {
                userDefaults.removeObject(forKey: StorageKey.userName)
            }
        }
    }

    @Published public var targets: [FacebookTarget] = [] {
        didSet {
            if let encoded = try? JSONEncoder().encode(targets) {
                userDefaults.set(encoded, forKey: StorageKey.targets)
            }
        }
    }

    @Published public var selectedTargetID: String? = nil {
        didSet {
            if let selectedTargetID {
                userDefaults.set(selectedTargetID, forKey: StorageKey.selectedTargetID)
            } else {
                userDefaults.removeObject(forKey: StorageKey.selectedTargetID)
            }
        }
    }

    public var selectedTarget: FacebookTarget? {
        guard let selectedTargetID else {
            return targets.first
        }
        return targets.first(where: { $0.id == selectedTargetID }) ?? targets.first
    }

    @Published public var liveTitle: String = "" {
        didSet { userDefaults.set(liveTitle, forKey: StorageKey.liveTitle) }
    }

    @Published public var liveDescription: String = "" {
        didSet { userDefaults.set(liveDescription, forKey: StorageKey.liveDescription) }
    }

    @Published public var privacy: LivePrivacy = .everyone {
        didSet { userDefaults.set(privacy.rawValue, forKey: StorageKey.privacy) }
    }

    @Published public var resolution: StreamResolution = .fhd1080 {
        didSet { userDefaults.set(resolution.rawValue, forKey: StorageKey.resolution) }
    }

    @Published public var isLoading: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public var activeLiveVideo: CreatedLiveVideo? = nil

    private let userDefaults: UserDefaults
    private let urlSession: URLSession
    private var authSession: ASWebAuthenticationSession?

    public init(
        userDefaults: UserDefaults = .standard,
        urlSession: URLSession = .shared
    ) {
        self.userDefaults = userDefaults
        self.urlSession = urlSession
        super.init()
        loadPersistedState()
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWindow
        }
        if let firstWindow = scenes.flatMap(\.windows).first {
            return firstWindow
        }
        return ASPresentationAnchor()
    }

    // MARK: - OAuth & Manual Login

    /// Tạo URL đăng nhập Facebook OAuth sử dụng HTTPS redirect URI chuẩn của Meta.
    public func buildOAuthURL() -> URL? {
        let trimmedAppID = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAppID.isEmpty else {
            return nil
        }

        var components = URLComponents(string: "https://www.facebook.com/\(Self.graphAPIVersion)/dialog/oauth")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedAppID),
            URLQueryItem(name: "redirect_uri", value: Self.oauthRedirectURI),
            URLQueryItem(name: "response_type", value: "token"),
            URLQueryItem(name: "display", value: "touch"),
            URLQueryItem(name: "scope", value: Self.oauthScopes)
        ]
        return components?.url
    }

    /// Xử lý URL callback từ Facebook OAuth (WKWebView hoặc ASWebAuthenticationSession).
    /// Trả về `true` nếu URL thuộc `oauthRedirectURI` và đã được xử lý.
    public func handleOAuthCallbackURL(_ url: URL) async -> Bool {
        guard url.absoluteString.hasPrefix(Self.oauthRedirectURI) else {
            return false
        }

        let params = Self.parseCallbackParameters(from: url)
        if let errMsg = params["error_description"] ?? params["error_message"] ?? params["error"] {
            isLoading = false
            let lower = errMsg.lowercased()
            if !lower.contains("cancel") && !lower.contains("denied") {
                errorMessage = FacebookLiveError.oauthFailed(errMsg).errorDescription
            } else {
                errorMessage = "Bạn đã huỷ đăng nhập Facebook."
            }
            return true
        }

        guard let token = params["access_token"], !token.isEmpty else {
            isLoading = false
            errorMessage = FacebookLiveError.oauthFailed("Không nhận được access_token từ Facebook.").errorDescription
            return true
        }

        errorMessage = nil
        userAccessToken = token
        isLoggedIn = true
        await fetchTargets()
        return true
    }

    /// Mở phiên đăng nhập Facebook OAuth qua ASWebAuthenticationSession (nếu dùng luồng session hệ thống).
    public func loginWithFacebook() {
        let trimmedAppID = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAppID.isEmpty else {
            errorMessage = FacebookLiveError.missingAppID.errorDescription
            return
        }

        guard let authURL = buildOAuthURL() else {
            errorMessage = FacebookLiveError.invalidOAuthURL.errorDescription
            return
        }

        errorMessage = nil
        isLoading = true

        let session = ASWebAuthenticationSession(
            url: authURL,
            callbackURLScheme: Self.callbackScheme
        ) { [weak self] callbackURL, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.authSession = nil

                if let error {
                    self.isLoading = false
                    if let authError = error as? ASWebAuthenticationSessionError,
                       authError.code == .canceledLogin {
                        return
                    }
                    self.errorMessage = FacebookLiveError.oauthFailed(error.localizedDescription).errorDescription
                    return
                }

                guard let callbackURL else {
                    self.isLoading = false
                    self.errorMessage = FacebookLiveError.invalidResponse.errorDescription
                    return
                }

                _ = await self.handleOAuthCallbackURL(callbackURL)
            }
        }

        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session

        if !session.start() {
            authSession = nil
            isLoading = false
            errorMessage = FacebookLiveError.oauthFailed("Không thể mở trình duyệt đăng nhập Facebook.").errorDescription
        }
    }

    /// Đăng nhập nhanh bằng User Access Token dán từ Graph API Explorer.
    public func loginWithManualToken(_ token: String) async {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = FacebookLiveError.missingAccessToken.errorDescription
            return
        }

        errorMessage = nil
        userAccessToken = trimmed
        await fetchTargets()
    }

    // MARK: - Graph API v21.0

    /// Lấy thông tin Nick cá nhân (/me) và danh sách Fanpage quản lý (/me/accounts).
    public func fetchTargets() async {
        let token = userAccessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            isLoggedIn = false
            errorMessage = FacebookLiveError.missingAccessToken.errorDescription
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            // 1. Lấy thông tin Nick cá nhân
            let meURL = try buildGraphURL(
                path: "me",
                queryItems: [
                    URLQueryItem(name: "fields", value: "id,name"),
                    URLQueryItem(name: "access_token", value: token)
                ]
            )
            let me: GraphMeResponse = try await performGET(url: meURL)

            userName = me.name
            isLoggedIn = true

            var loadedTargets: [FacebookTarget] = []

            // 2. Lấy danh sách Fanpage quản lý (nếu có quyền pages_show_list)
            if let accountsURL = try? buildGraphURL(
                path: "me/accounts",
                queryItems: [
                    URLQueryItem(name: "fields", value: "id,name,access_token"),
                    URLQueryItem(name: "limit", value: "100"),
                    URLQueryItem(name: "access_token", value: token)
                ]
            ) {
                if let accounts: GraphAccountsResponse = try? await performGET(url: accountsURL) {
                    let pageTargets = accounts.data.compactMap { page -> FacebookTarget? in
                        guard let pageToken = page.accessToken, !pageToken.isEmpty else { return nil }
                        return FacebookTarget(
                            id: page.id,
                            name: page.name,
                            isPage: true,
                            accessToken: pageToken
                        )
                    }
                    loadedTargets.append(contentsOf: pageTargets)
                }
            }

            // 3. Thêm Nick cá nhân
            loadedTargets.append(
                FacebookTarget(
                    id: me.id,
                    name: me.name,
                    isPage: false,
                    accessToken: token
                )
            )

            targets = loadedTargets

            if let currentID = selectedTargetID,
               loadedTargets.contains(where: { $0.id == currentID }) {
                selectedTargetID = currentID
            } else {
                selectedTargetID = loadedTargets.first(where: { $0.isPage })?.id ?? loadedTargets.first?.id
            }
        } catch {
            isLoggedIn = false
            errorMessage = error.localizedDescription
        }
    }

    /// Tạo phiên Facebook Live Video ngay lập tức (LIVE_NOW) trên đích đã chọn và trả về URL RTMPS + Stream Key.
    public func createLiveVideo() async throws -> CreatedLiveVideo {
        guard let target = selectedTarget else {
            let err = FacebookLiveError.noTargetSelected
            errorMessage = err.errorDescription
            throw err
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let url = try buildGraphURL(path: "\(target.id)/live_videos", queryItems: [])
            var formFields: [(String, String)] = [
                ("status", "LIVE_NOW"),
                ("access_token", target.accessToken)
            ]

            let trimmedTitle = liveTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                formFields.append(("title", trimmedTitle))
            }

            let trimmedDesc = liveDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedDesc.isEmpty {
                formFields.append(("description", trimmedDesc))
            }

            if !target.isPage {
                formFields.append(("privacy", "{\"value\":\"\(privacy.graphValue)\"}"))
            }

            let response: GraphCreateLiveVideoResponse = try await performPOST(
                url: url,
                formFields: formFields
            )

            let rawStreamURL = (response.secureStreamURL?.isEmpty == false)
                ? response.secureStreamURL
                : response.streamURL

            guard let fullURL = rawStreamURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !fullURL.isEmpty,
                  let (rtmpURL, streamKey) = Self.splitStreamURL(fullURL) else {
                throw FacebookLiveError.invalidStreamURL
            }

            let created = CreatedLiveVideo(
                liveVideoID: response.id,
                rtmpURL: rtmpURL,
                streamKey: streamKey,
                targetAccessToken: target.accessToken
            )
            activeLiveVideo = created
            return created
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    /// Kết thúc phiên Live Video đang phát trên Facebook Graph API.
    public func endActiveLiveVideo() async {
        guard let active = activeLiveVideo else { return }
        activeLiveVideo = nil

        guard let url = try? buildGraphURL(path: active.liveVideoID, queryItems: []) else {
            return
        }

        let fields: [(String, String)] = [
            ("end_live_video", "true"),
            ("access_token", active.targetAccessToken)
        ]

        do {
            let _: GraphEndLiveVideoResponse = try await performPOST(url: url, formFields: fields)
        } catch {
            #if DEBUG
            print("[FacebookLiveService] End live video warning: \(error.localizedDescription)")
            #endif
        }
    }

    /// Đăng xuất Facebook và xoá toàn bộ token / danh sách đích đã lưu.
    public func logout() {
        authSession?.cancel()
        authSession = nil
        userAccessToken = ""
        isLoggedIn = false
        userName = nil
        targets = []
        selectedTargetID = nil
        activeLiveVideo = nil
        errorMessage = nil
    }

    // MARK: - Persistence

    private func loadPersistedState() {
        let savedAppID = userDefaults.string(forKey: StorageKey.appID)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        appID = savedAppID.isEmpty ? Self.defaultAppID : savedAppID
        userAccessToken = userDefaults.string(forKey: StorageKey.userAccessToken) ?? ""
        userName = userDefaults.string(forKey: StorageKey.userName)
        liveTitle = userDefaults.string(forKey: StorageKey.liveTitle) ?? ""
        liveDescription = userDefaults.string(forKey: StorageKey.liveDescription) ?? ""

        if let rawPrivacy = userDefaults.string(forKey: StorageKey.privacy),
           let decodedPrivacy = LivePrivacy(rawValue: rawPrivacy) {
            privacy = decodedPrivacy
        }

        if let rawResolution = userDefaults.string(forKey: StorageKey.resolution),
           let decodedResolution = StreamResolution(rawValue: rawResolution) {
            resolution = decodedResolution
        }

        if let data = userDefaults.data(forKey: StorageKey.targets),
           let decodedTargets = try? JSONDecoder().decode([FacebookTarget].self, from: data) {
            targets = decodedTargets
        }

        if let savedTargetID = userDefaults.string(forKey: StorageKey.selectedTargetID),
           targets.contains(where: { $0.id == savedTargetID }) {
            selectedTargetID = savedTargetID
        } else {
            selectedTargetID = targets.first?.id
        }

        isLoggedIn = !userAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !targets.isEmpty
    }

    // MARK: - Networking Helpers

    private func buildGraphURL(path: String, queryItems: [URLQueryItem]) throws -> URL {
        var components = URLComponents(string: "https://graph.facebook.com/\(Self.graphAPIVersion)/\(path)")
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }
        guard let url = components?.url else {
            throw FacebookLiveError.invalidResponse
        }
        return url
    }

    private func performGET<T: Decodable>(url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        return try await executeRequest(request)
    }

    private func performPOST<T: Decodable>(url: URL, formFields: [(String, String)]) async throws -> T {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.encodeFormBody(formFields)
        return try await executeRequest(request)
    }

    private func executeRequest<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await urlSession.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw FacebookLiveError.invalidResponse
        }

        if !(200...299).contains(httpResponse.statusCode) {
            if let graphError = try? JSONDecoder().decode(GraphErrorEnvelope.self, from: data) {
                throw FacebookLiveError.graphAPIError(graphError.error.message)
            }
            throw FacebookLiveError.graphAPIError("HTTP \(httpResponse.statusCode)")
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            if let graphError = try? JSONDecoder().decode(GraphErrorEnvelope.self, from: data) {
                throw FacebookLiveError.graphAPIError(graphError.error.message)
            }
            throw FacebookLiveError.invalidResponse
        }
    }

    nonisolated private static func encodeFormBody(_ fields: [(String, String)]) -> Data? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")

        let body = fields.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")

        return body.data(using: .utf8)
    }

    nonisolated private static func parseCallbackParameters(from url: URL) -> [String: String] {
        var result: [String: String] = [:]

        if let query = url.query {
            for (k, v) in parseKeyValuePairs(query) {
                result[k] = v
            }
        }
        if let fragment = url.fragment {
            for (k, v) in parseKeyValuePairs(fragment) {
                result[k] = v
            }
        }
        return result
    }

    nonisolated private static func parseKeyValuePairs(_ raw: String) -> [(String, String)] {
        raw.split(separator: "&").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let key = String(parts[0]).removingPercentEncoding ?? String(parts[0])
            let value = String(parts[1])
                .replacingOccurrences(of: "+", with: " ")
                .removingPercentEncoding ?? String(parts[1])
            return (key, value)
        }
    }

    /// Tách `secure_stream_url` tại dấu `/` cuối cùng thành `(rtmpURL có '/' cuối, streamKey)`.
    nonisolated public static func splitStreamURL(_ fullURL: String) -> (rtmpURL: String, streamKey: String)? {
        guard let lastSlashIndex = fullURL.lastIndex(of: "/") else {
            return nil
        }
        let rtmpURL = String(fullURL[...lastSlashIndex])
        let keyStart = fullURL.index(after: lastSlashIndex)
        let streamKey = String(fullURL[keyStart...])

        guard !rtmpURL.isEmpty, !streamKey.isEmpty else {
            return nil
        }
        return (rtmpURL: rtmpURL, streamKey: streamKey)
    }
}

// MARK: - Graph API Decodable Models

private struct GraphErrorEnvelope: Decodable {
    let error: GraphErrorDetail
}

private struct GraphErrorDetail: Decodable {
    let message: String
}

private struct GraphMeResponse: Decodable {
    let id: String
    let name: String
}

private struct GraphAccountsResponse: Decodable {
    let data: [GraphPageItem]
}

private struct GraphPageItem: Decodable {
    let id: String
    let name: String
    let accessToken: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case accessToken = "access_token"
    }
}

private struct GraphCreateLiveVideoResponse: Decodable {
    let id: String
    let secureStreamURL: String?
    let streamURL: String?

    enum CodingKeys: String, CodingKey {
        case id
        case secureStreamURL = "secure_stream_url"
        case streamURL = "stream_url"
    }
}

private struct GraphEndLiveVideoResponse: Decodable {
    let id: String?
}
