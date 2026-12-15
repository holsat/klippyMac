import Foundation

/// Persistent user configuration mirroring KDE Klipper preferences + iCloud sync/backup.
public struct KlippySettings: Codable, Equatable, Sendable {
    public var maxHistorySize: Int
    public var ignoreDuplicates: Bool
    public var preventEmptyClipboard: Bool
    public var ignoreImages: Bool
    public var ignoreWhitespaceOnly: Bool
    public var ignoreConcealedContent: Bool
    public var autoPasteOnSelect: Bool
    public var popupAtMouseCursor: Bool
    public var showActionsAutomatically: Bool
    public var excludedBundleIDs: [String]
    public var syncEnabled: Bool
    public var autoBackupEnabled: Bool
    public var backupIntervalHours: Int
    public var maxBackupsToKeep: Int
    public var lastSyncDate: Date?
    public var lastBackupDate: Date?

    public init(
        maxHistorySize: Int = 100,
        ignoreDuplicates: Bool = true,
        preventEmptyClipboard: Bool = true,
        ignoreImages: Bool = false,
        ignoreWhitespaceOnly: Bool = true,
        ignoreConcealedContent: Bool = true,
        autoPasteOnSelect: Bool = false,
        popupAtMouseCursor: Bool = true,
        showActionsAutomatically: Bool = false,
        excludedBundleIDs: [String] = [
            "com.1password.1password",
            "com.agilebits.onepassword7",
            "com.bitwarden.desktop",
            "com.apple.keychainaccess",
            "org.keepassxc.keepassxc"
        ],
        syncEnabled: Bool = true,
        autoBackupEnabled: Bool = true,
        backupIntervalHours: Int = 24,
        maxBackupsToKeep: Int = 10,
        lastSyncDate: Date? = nil,
        lastBackupDate: Date? = nil
    ) {
        self.maxHistorySize = max(5, min(2048, maxHistorySize))
        self.ignoreDuplicates = ignoreDuplicates
        self.preventEmptyClipboard = preventEmptyClipboard
        self.ignoreImages = ignoreImages
        self.ignoreWhitespaceOnly = ignoreWhitespaceOnly
        self.ignoreConcealedContent = ignoreConcealedContent
        self.autoPasteOnSelect = autoPasteOnSelect
        self.popupAtMouseCursor = popupAtMouseCursor
        self.showActionsAutomatically = showActionsAutomatically
        self.excludedBundleIDs = excludedBundleIDs
        self.syncEnabled = syncEnabled
        self.autoBackupEnabled = autoBackupEnabled
        self.backupIntervalHours = max(1, backupIntervalHours)
        self.maxBackupsToKeep = max(1, maxBackupsToKeep)
        self.lastSyncDate = lastSyncDate
        self.lastBackupDate = lastBackupDate
    }
}
