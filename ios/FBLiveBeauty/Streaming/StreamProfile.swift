import Foundation

/// Loại kênh phát sóng Facebook Live.
public enum ChannelType: String, CaseIterable, Codable, Identifiable {
    case fanpage
    case personal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fanpage:
            return "Fanpage"
        case .personal:
            return "Nick cá nhân"
        }
    }
}

/// Độ phân giải & bitrate phát sóng dọc (Portrait 9:16) tối ưu cho Facebook Live.
public enum StreamResolution: String, CaseIterable, Codable, Identifiable {
    case hd720
    case fhd1080

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hd720:
            return "720p (Ổn định)"
        case .fhd1080:
            return "1080p (Sắc nét)"
        }
    }

    /// Chiều rộng khung hình dọc (portrait).
    public var width: Int {
        switch self {
        case .hd720:
            return 720
        case .fhd1080:
            return 1080
        }
    }

    /// Chiều cao khung hình dọc (portrait).
    public var height: Int {
        switch self {
        case .hd720:
            return 1280
        case .fhd1080:
            return 1920
        }
    }

    /// Bitrate video mục tiêu (bps) tối ưu độ nét cho Facebook Live.
    public var bitrate: Int {
        switch self {
        case .hd720:
            return 4_000_000
        case .fhd1080:
            return 6_000_000
        }
    }
}

/// Cấu hình một kênh Facebook Live (Fanpage hoặc Nick cá nhân).
public struct StreamProfile: Codable, Identifiable, Equatable {
    public static let defaultFacebookRTMPURL = "rtmps://live-api-s.facebook.com:443/rtmp/"

    public var id: UUID
    public var name: String
    public var channelType: ChannelType
    public var rtmpURL: String
    public var streamKey: String
    public var resolution: StreamResolution

    public init(
        id: UUID = UUID(),
        name: String,
        channelType: ChannelType = .fanpage,
        rtmpURL: String = StreamProfile.defaultFacebookRTMPURL,
        streamKey: String = "",
        resolution: StreamResolution = .fhd1080
    ) {
        self.id = id
        self.name = name
        self.channelType = channelType
        self.rtmpURL = rtmpURL
        self.streamKey = streamKey
        self.resolution = resolution
    }

    /// Kiểm tra cấu hình đã sẵn sàng phát sóng chưa.
    public var isReadyToStream: Bool {
        !rtmpURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !streamKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
