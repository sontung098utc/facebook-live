import Foundation
import SwiftUI

/// Quản lý & lưu trữ danh sách kênh Facebook Live trong UserDefaults.
@MainActor
public final class ProfileStore: ObservableObject {
    private static let profilesStorageKey = "fblivebeauty.stream_profiles.v1"
    private static let selectedProfileIDStorageKey = "fblivebeauty.selected_profile_id.v1"

    @Published public var profiles: [StreamProfile] = [] {
        didSet {
            saveProfiles()
        }
    }

    @Published public var selectedProfileID: UUID? {
        didSet {
            saveSelectedProfileID()
        }
    }

    public var selectedProfile: StreamProfile? {
        guard let selectedProfileID else {
            return profiles.first
        }
        return profiles.first(where: { $0.id == selectedProfileID }) ?? profiles.first
    }

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        load()
    }

    public func add(_ profile: StreamProfile) {
        profiles.append(profile)
        selectedProfileID = profile.id
    }

    public func update(_ profile: StreamProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else {
            add(profile)
            return
        }
        profiles[index] = profile
    }

    public func delete(at offsets: IndexSet) {
        let removedIDs = offsets.compactMap { index -> UUID? in
            guard profiles.indices.contains(index) else { return nil }
            return profiles[index].id
        }
        profiles.remove(atOffsets: offsets)
        if let currentID = selectedProfileID, removedIDs.contains(currentID) {
            selectedProfileID = profiles.first?.id
        }
    }

    public func delete(id: UUID) {
        profiles.removeAll { $0.id == id }
        if selectedProfileID == id {
            selectedProfileID = profiles.first?.id
        }
    }

    // MARK: - Persistence

    private func load() {
        if let data = userDefaults.data(forKey: Self.profilesStorageKey),
           let decoded = try? JSONDecoder().decode([StreamProfile].self, from: data) {
            profiles = decoded
        }

        if let idString = userDefaults.string(forKey: Self.selectedProfileIDStorageKey),
           let uuid = UUID(uuidString: idString),
           profiles.contains(where: { $0.id == uuid }) {
            selectedProfileID = uuid
        } else {
            selectedProfileID = profiles.first?.id
        }
    }

    private func saveProfiles() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        userDefaults.set(data, forKey: Self.profilesStorageKey)
    }

    private func saveSelectedProfileID() {
        if let id = selectedProfileID {
            userDefaults.set(id.uuidString, forKey: Self.selectedProfileIDStorageKey)
        } else {
            userDefaults.removeObject(forKey: Self.selectedProfileIDStorageKey)
        }
    }
}
