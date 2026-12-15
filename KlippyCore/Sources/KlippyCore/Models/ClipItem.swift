import Foundation
import CryptoKit

/// The kind of payload stored in a clipboard entry.
public enum ClipContentType: String, Codable, Sendable, CaseIterable {
    case text
    case richText
    case url
    case image
    case fileURL
}

/// A single clipboard history entry, designed for cross-device sync and backup.
public struct ClipItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var contentType: ClipContentType
    public var textContent: String?
    public var rtfData: Data?
    public var imageData: Data?
    public var fileURLString: String?
    public var contentHash: String
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    public var deviceID: String
    public var deviceName: String
    public var createdAt: Date
    public var updatedAt: Date
    public var isPinned: Bool
    public var isDeleted: Bool

    public init(
        id: UUID = UUID(),
        contentType: ClipContentType,
        textContent: String? = nil,
        rtfData: Data? = nil,
        imageData: Data? = nil,
        fileURLString: String? = nil,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        deviceID: String = DeviceInfo.currentDeviceID,
        deviceName: String = DeviceInfo.currentDeviceName,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        isDeleted: Bool = false
    ) {
        self.id = id
        self.contentType = contentType
        self.textContent = textContent
        self.rtfData = rtfData
        self.imageData = imageData
        self.fileURLString = fileURLString
        self.contentHash = Self.computeHash(
            contentType: contentType,
            textContent: textContent,
            rtfData: rtfData,
            imageData: imageData,
            fileURLString: fileURLString
        )
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.isDeleted = isDeleted
    }

    /// Recomputes `contentHash` after editing text or payload.
    public mutating func refreshHashAndTimestamp() {
        self.contentHash = Self.computeHash(
            contentType: contentType,
            textContent: textContent,
            rtfData: rtfData,
            imageData: imageData,
            fileURLString: fileURLString
        )
        self.updatedAt = Date()
    }

    /// Short single-line summary suitable for menu bars and list rows.
    public var previewText: String {
        switch contentType {
        case .text, .richText, .url:
            let raw = textContent ?? ""
            let collapsed = raw
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if collapsed.isEmpty {
                return "(Empty)"
            }
            if collapsed.count > 140 {
                return String(collapsed.prefix(140)) + "…"
            }
            return collapsed
        case .image:
            if let data = imageData {
                let kb = max(1, data.count / 1024)
                return "Image (\(kb) KB)"
            }
            return "Image"
        case .fileURL:
            if let path = fileURLString {
                return URL(fileURLWithPath: path).lastPathComponent
            }
            return "File"
        }
    }

    public static func computeHash(
        contentType: ClipContentType,
        textContent: String?,
        rtfData: Data?,
        imageData: Data?,
        fileURLString: String?
    ) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(contentType.rawValue.utf8))
        if let textContent {
            hasher.update(data: Data(textContent.utf8))
        }
        if let rtfData {
            hasher.update(data: rtfData)
        }
        if let imageData {
            hasher.update(data: imageData)
        }
        if let fileURLString {
            hasher.update(data: Data(fileURLString.utf8))
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Platform-safe device identifier and name helpers.
public enum DeviceInfo {
    private static let deviceIDKey = "com.klippy.deviceID"

    public static var currentDeviceID: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIDKey) {
            return existing
        }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: deviceIDKey)
        return created
    }

    public static var currentDeviceName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #elseif os(iOS)
        return ProcessInfo.processInfo.hostName
        #else
        return "Apple Device"
        #endif
    }
}
