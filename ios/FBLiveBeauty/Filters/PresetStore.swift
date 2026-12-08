import Combine
import Foundation

/// Observable store managing active beauty filter settings and UserDefaults persistence.
@MainActor
public final class PresetStore: ObservableObject {
    private static let defaultSettingsKey = "com.internal.fblivebeauty.defaultBeautySettings.v6"
    private let userDefaults: UserDefaults
    private var isApplyingPreset = false

    @Published public var currentSettings: BeautySettings {
        didSet {
            guard !isApplyingPreset else { return }
            let matched = BeautyPreset.allCases.first { $0.settings == currentSettings }
            if selectedPreset != matched {
                selectedPreset = matched
            }
        }
    }

    @Published public var selectedPreset: BeautyPreset?

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        if let data = userDefaults.data(forKey: Self.defaultSettingsKey),
           let decoded = try? JSONDecoder().decode(BeautySettings.self, from: data) {
            let clamped = decoded.clamped
            self.currentSettings = clamped
            self.selectedPreset = BeautyPreset.allCases.first { $0.settings == clamped }
        } else {
            self.currentSettings = BeautyPreset.brightClear.settings
            self.selectedPreset = .brightClear
        }
    }

    /// Applies one of the built-in beauty presets immediately.
    public func apply(preset: BeautyPreset) {
        isApplyingPreset = true
        selectedPreset = preset
        currentSettings = preset.settings
        isApplyingPreset = false
    }

    /// Persists the current settings as the default loaded on next app launch.
    public func saveAsDefault() {
        let clamped = currentSettings.clamped
        if let encoded = try? JSONEncoder().encode(clamped) {
            userDefaults.set(encoded, forKey: Self.defaultSettingsKey)
        }
    }

    /// Resets all beauty parameters back to the untouched `.original` preset.
    public func resetToOriginal() {
        apply(preset: .original)
    }
}
