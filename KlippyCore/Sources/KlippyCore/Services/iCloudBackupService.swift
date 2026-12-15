import Foundation
import Observation

/// Metadata about a saved Klippy backup file.
public struct BackupMetadata: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public var url: URL
    public var filename: String
    public var createdAt: Date
    public var deviceName: String
    public var itemCount: Int
    public var fileSizeBytes: Int64
    public var isiCloudDrive: Bool

    public init(
        url: URL,
        filename: String,
        createdAt: Date,
        deviceName: String,
        itemCount: Int,
        fileSizeBytes: Int64,
        isiCloudDrive: Bool
    ) {
        self.url = url
        self.filename = filename
        self.createdAt = createdAt
        self.deviceName = deviceName
        self.itemCount = itemCount
        self.fileSizeBytes = fileSizeBytes
        self.isiCloudDrive = isiCloudDrive
    }
}

/// Manages automatic and manual backups of clipboard history, pinned items, rules, and settings to iCloud Drive.
@MainActor
@Observable
public final class iCloudBackupService {
    public static let backupFileExtension = "kclipbackup"

    public private(set) var backups: [BackupMetadata] = []
    public private(set) var isBackingUp: Bool = false
    public private(set) var isiCloudDriveAvailable: Bool = false
    public private(set) var lastError: String?

    private let containerIdentifier: String
    private let localFallbackDirectory: URL?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        containerIdentifier: String = CloudSyncService.defaultContainerIdentifier,
        localFallbackDirectory: URL? = nil
    ) {
        self.containerIdentifier = containerIdentifier
        self.localFallbackDirectory = localFallbackDirectory

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    /// Resolves the iCloud Drive backup directory if available, otherwise falls back to local Application Support.
    public func resolveBackupDirectory() -> (url: URL, isiCloud: Bool) {
        if let ubiquityURL = FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier) {
            let docs = ubiquityURL
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("Backups", isDirectory: true)
            try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            isiCloudDriveAvailable = true
            return (docs, true)
        }

        isiCloudDriveAvailable = false
        let fallback = localFallbackDirectory ?? ClipboardHistoryStore.defaultStorageDirectory()
            .appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return (fallback, false)
    }

    /// Refreshes the list of available backups from iCloud Drive (or local fallback).
    public func refreshBackups() {
        let (directory, isiCloud) = resolveBackupDirectory()
        let fm = FileManager.default

        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            backups = []
            return
        }

        let parsed: [BackupMetadata] = urls
            .filter { $0.pathExtension == Self.backupFileExtension }
            .compactMap { url in
                // Trigger iCloud download if needed
                if isiCloud {
                    try? fm.startDownloadingUbiquitousItem(at: url)
                }
                guard let data = try? Data(contentsOf: url),
                      let snapshot = try? decoder.decode(KlippyBackupSnapshot.self, from: data) else {
                    return nil
                }
                let attrs = try? url.resourceValues(forKeys: [.fileSizeKey])
                let size = Int64(attrs?.fileSize ?? data.count)
                return BackupMetadata(
                    url: url,
                    filename: url.lastPathComponent,
                    createdAt: snapshot.createdAt,
                    deviceName: snapshot.deviceName,
                    itemCount: snapshot.items.count,
                    fileSizeBytes: size,
                    isiCloudDrive: isiCloud
                )
            }
            .sorted { $0.createdAt > $1.createdAt }

        backups = parsed
    }

    /// Creates a new backup snapshot in iCloud Drive (or local fallback) and prunes old backups.
    @discardableResult
    public func createBackup(from store: ClipboardHistoryStore) -> BackupMetadata? {
        isBackingUp = true
        lastError = nil
        defer { isBackingUp = false }

        let (directory, isiCloud) = resolveBackupDirectory()
        let snapshot = store.exportSnapshot()

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = formatter.string(from: snapshot.createdAt)
        let filename = "klippy-backup-\(timestamp).\(Self.backupFileExtension)"
        let fileURL = directory.appendingPathComponent(filename)

        do {
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)

            store.settings.lastBackupDate = snapshot.createdAt
            pruneOldBackups(in: directory, maxToKeep: store.settings.maxBackupsToKeep)
            refreshBackups()

            return backups.first(where: { $0.url == fileURL }) ?? BackupMetadata(
                url: fileURL,
                filename: filename,
                createdAt: snapshot.createdAt,
                deviceName: snapshot.deviceName,
                itemCount: snapshot.items.count,
                fileSizeBytes: Int64(data.count),
                isiCloudDrive: isiCloud
            )
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Restores a backup from a given URL into `store`.
    public func restoreBackup(from url: URL, into store: ClipboardHistoryStore, replaceExisting: Bool) throws {
        let data = try Data(contentsOf: url)
        let snapshot = try decoder.decode(KlippyBackupSnapshot.self, from: data)
        store.restoreSnapshot(snapshot, replaceExisting: replaceExisting)
    }

    /// Exports a backup snapshot to an arbitrary user-selected URL.
    public func exportBackup(from store: ClipboardHistoryStore, to url: URL) throws {
        let snapshot = store.exportSnapshot()
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    /// Runs an automatic backup if `autoBackupEnabled` is true and the configured interval has elapsed.
    public func performAutoBackupIfNeeded(store: ClipboardHistoryStore) {
        guard store.settings.autoBackupEnabled else { return }
        let interval = TimeInterval(store.settings.backupIntervalHours) * 3600
        if let last = store.settings.lastBackupDate,
           Date().timeIntervalSince(last) < interval {
            return
        }
        _ = createBackup(from: store)
    }

    public func deleteBackup(_ metadata: BackupMetadata) {
        try? FileManager.default.removeItem(at: metadata.url)
        refreshBackups()
    }

    private func pruneOldBackups(in directory: URL, maxToKeep: Int) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let backupURLs = urls
            .filter { $0.pathExtension == Self.backupFileExtension }
            .sorted { lhs, rhs in
                let d1 = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let d2 = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return d1 > d2
            }

        guard backupURLs.count > maxToKeep else { return }
        for oldURL in backupURLs.dropFirst(maxToKeep) {
            try? fm.removeItem(at: oldURL)
        }
    }
}
