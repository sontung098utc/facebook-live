import Combine
import Foundation
#if canImport(TEBeautyKit)
import TEBeautyKit
#endif

/// Runtime activation state for the Tencent Beauty AR SDK license.
public enum LicenseStatus: Equatable, Sendable {
    case notConfigured
    case validating
    case active
    case failed(String)

    public var isActive: Bool {
        if case .active = self {
            return true
        }
        return false
    }
}

/// Manages Tencent Beauty AR (`TencentEffect_S1-07` / `TEBeautyKit`) license storage and runtime activation.
/// Persists URL and Key in `UserDefaults` so users can renew trial or paid licenses directly on iPhone
/// without rebuilding the `.ipa`.
@MainActor
public final class TencentLicenseStore: ObservableObject {
    public static let shared = TencentLicenseStore()

    private static let licenseURLKey = "com.internal.fblivebeauty.tencent.licenseURL"
    private static let licenseKeyKey = "com.internal.fblivebeauty.tencent.licenseKey"

    private let userDefaults: UserDefaults

    @Published public var licenseURL: String
    @Published public var licenseKey: String
    @Published public private(set) var status: LicenseStatus = .notConfigured

    /// Actual runtime Bundle ID of the installed app.
    /// Important: Sideloadly or free Apple ID signing may rewrite the Bundle ID,
    /// so users MUST copy this exact runtime value when registering on Tencent Cloud Console.
    public var currentBundleID: String {
        Bundle.main.bundleIdentifier ?? "com.internal.fblivebeauty"
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.licenseURL = userDefaults.string(forKey: Self.licenseURLKey) ?? ""
        self.licenseKey = userDefaults.string(forKey: Self.licenseKeyKey) ?? ""

        if !licenseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validateAndActivate()
        }
    }

    /// Saves the entered License URL & Key and validates them against Tencent's `TELicenseCheck` (`TEBeautyKit.setTELicense`).
    public func validateAndActivate() {
        let trimmedURL = licenseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)

        licenseURL = trimmedURL
        licenseKey = trimmedKey
        userDefaults.set(trimmedURL, forKey: Self.licenseURLKey)
        userDefaults.set(trimmedKey, forKey: Self.licenseKeyKey)

        guard !trimmedURL.isEmpty, !trimmedKey.isEmpty else {
            status = .notConfigured
            TencentBeautyEngine.shared.setEnabled(false)
            return
        }

        status = .validating

        #if canImport(TEBeautyKit)
        TEBeautyKit.setTELicense(trimmedURL, key: trimmedKey) { [weak self] authResult, errorMsg in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if authResult == 0 {
                    self.status = .active
                    TencentBeautyEngine.shared.setEnabled(true)
                    TencentBeautyEngine.shared.initializeIfNeeded()
                } else {
                    let message = (errorMsg?.isEmpty == false)
                        ? errorMsg!
                        : "Xác thực thất bại (mã lỗi \(authResult)). Kiểm tra lại Bundle ID, URL và Key."
                    self.status = .failed(message)
                    TencentBeautyEngine.shared.setEnabled(false)
                }
            }
        }
        #else
        status = .failed("SDK Tencent Beauty AR (TEBeautyKit) chưa được tích hợp trong bản build này.")
        TencentBeautyEngine.shared.setEnabled(false)
        #endif
    }

    /// Clears stored Tencent license credentials and returns to the built-in Metal fallback filter.
    public func clearLicense() {
        licenseURL = ""
        licenseKey = ""
        userDefaults.removeObject(forKey: Self.licenseURLKey)
        userDefaults.removeObject(forKey: Self.licenseKeyKey)
        status = .notConfigured
        TencentBeautyEngine.shared.setEnabled(false)
    }
}
