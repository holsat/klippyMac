import CloudKit
import Foundation
import Observation

/// Current state of iCloud CloudKit synchronization.
public enum CloudSyncStatus: Equatable, Sendable {
    case idle
    case syncing
    case synced(Date)
    case unavailable(String)
    case error(String)

    public var displayText: String {
        switch self {
        case .idle:
            return "Ready"
        case .syncing:
            return "Syncing with iCloud…"
        case .synced(let date):
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            return "Synced \(formatter.localizedString(for: date, relativeTo: Date()))"
        case .unavailable(let reason):
            return reason
        case .error(let message):
            return "Sync error: \(message)"
        }
    }
}

/// Handles CloudKit private-database synchronization of clipboard items and action rules between Mac and iPhone.
/// Uses a custom `CKRecordZone` + `recordZoneChanges` so no manual CloudKit Dashboard indexes are required.
@MainActor
@Observable
public final class CloudSyncService {
    public static let defaultContainerIdentifier = "iCloud.com.klippy.app"
    public static let zoneID = CKRecordZone.ID(zoneName: "KlippyZone", ownerName: CKCurrentUserDefaultName)
    public static let clipItemRecordType = "ClipItem"
    public static let actionRuleRecordType = "ClipActionRule"

    public private(set) var status: CloudSyncStatus = .idle
    public private(set) var isAvailable: Bool = false

    private let containerIdentifier: String
    private var container: CKContainer? {
        guard FileManager.default.ubiquityIdentityToken != nil else {
            return nil
        }
        return CKContainer(identifier: containerIdentifier)
    }

    public init(containerIdentifier: String = CloudSyncService.defaultContainerIdentifier) {
        self.containerIdentifier = containerIdentifier
    }

    /// Checks whether the user is signed into iCloud and CloudKit is reachable.
    public func checkAccountStatus() async -> Bool {
        guard let container else {
            isAvailable = false
            status = .unavailable("Sign in to iCloud in System Settings to enable sync.")
            return false
        }

        do {
            let accountStatus = try await container.accountStatus()
            switch accountStatus {
            case .available:
                isAvailable = true
                return true
            case .noAccount:
                isAvailable = false
                status = .unavailable("No iCloud account signed in.")
                return false
            case .restricted:
                isAvailable = false
                status = .unavailable("iCloud account is restricted.")
                return false
            case .couldNotDetermine, .temporarilyUnavailable:
                isAvailable = false
                status = .unavailable("iCloud account status temporarily unavailable.")
                return false
            @unknown default:
                isAvailable = false
                status = .unavailable("iCloud unavailable.")
                return false
            }
        } catch {
            isAvailable = false
            status = .unavailable("CloudKit not provisioned for this build (\(error.localizedDescription)).")
            return false
        }
    }

    /// Performs a full two-way sync: pulls remote changes into `store` and pushes recent local items.
    public func syncNow(with store: ClipboardHistoryStore) async {
        guard store.settings.syncEnabled else {
            status = .unavailable("iCloud Sync is disabled in Settings.")
            return
        }

        guard await checkAccountStatus(), let container else {
            return
        }

        status = .syncing
        let database = container.privateCloudDatabase

        do {
            try await ensureZoneExists(in: database)

            // 1. Pull remote ClipItems & ActionRules via zone changes (no queryable index needed)
            let (remoteItems, remoteRules) = try await fetchZoneRecords(from: database)
            store.mergeRemoteItems(remoteItems)
            store.mergeRemoteRules(remoteRules)

            // 2. Push local active/recent items & rules
            let itemsToPush = Array(store.allItems.prefix(200))
            if !itemsToPush.isEmpty {
                try await pushClipItems(itemsToPush, to: database)
            }
            if !store.actionRules.isEmpty {
                try await pushActionRules(store.actionRules, to: database)
            }

            let now = Date()
            store.settings.lastSyncDate = now
            status = .synced(now)
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Pushes incremental item changes to CloudKit.
    public func pushItems(_ items: [ClipItem], enabled: Bool) async {
        guard enabled, !items.isEmpty else { return }
        guard await checkAccountStatus(), let container else { return }

        do {
            let database = container.privateCloudDatabase
            try await ensureZoneExists(in: database)
            try await pushClipItems(items, to: database)
            status = .synced(Date())
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    /// Registers a zone subscription so Mac & iPhone notify each other when clipboard items change.
    public func ensureSubscriptions() async {
        guard await checkAccountStatus(), let container else { return }
        let database = container.privateCloudDatabase
        try? await ensureZoneExists(in: database)

        let subscriptionID = "klippy-zone-changes"
        let subscription = CKRecordZoneSubscription(zoneID: Self.zoneID, subscriptionID: subscriptionID)

        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info

        _ = try? await database.save(subscription)
    }

    // MARK: - Record Mapping

    public static func record(from item: ClipItem) throws -> (CKRecord, [URL]) {
        let recordID = CKRecord.ID(recordName: item.id.uuidString, zoneID: zoneID)
        let record = CKRecord(recordType: clipItemRecordType, recordID: recordID)
        record["contentType"] = item.contentType.rawValue
        record["textContent"] = item.textContent
        record["fileURLString"] = item.fileURLString
        record["contentHash"] = item.contentHash
        record["sourceAppBundleID"] = item.sourceAppBundleID
        record["sourceAppName"] = item.sourceAppName
        record["deviceID"] = item.deviceID
        record["deviceName"] = item.deviceName
        record["createdAt"] = item.createdAt
        record["updatedAt"] = item.updatedAt
        record["isPinned"] = item.isPinned ? 1 : 0
        record["isDeleted"] = item.isDeleted ? 1 : 0

        var tempFiles: [URL] = []
        if let rtfData = item.rtfData {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("klippy-\(item.id.uuidString).rtf")
            try rtfData.write(to: url)
            record["rtfAsset"] = CKAsset(fileURL: url)
            tempFiles.append(url)
        }
        if let imageData = item.imageData {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("klippy-\(item.id.uuidString).png")
            try imageData.write(to: url)
            record["imageAsset"] = CKAsset(fileURL: url)
            tempFiles.append(url)
        }

        return (record, tempFiles)
    }

    public static func clipItem(from record: CKRecord) -> ClipItem? {
        guard let uuid = UUID(uuidString: record.recordID.recordName),
              let typeRaw = record["contentType"] as? String,
              let contentType = ClipContentType(rawValue: typeRaw) else {
            return nil
        }

        var rtfData: Data?
        if let asset = record["rtfAsset"] as? CKAsset, let url = asset.fileURL {
            rtfData = try? Data(contentsOf: url)
        }

        var imageData: Data?
        if let asset = record["imageAsset"] as? CKAsset, let url = asset.fileURL {
            imageData = try? Data(contentsOf: url)
        }

        return ClipItem(
            id: uuid,
            contentType: contentType,
            textContent: record["textContent"] as? String,
            rtfData: rtfData,
            imageData: imageData,
            fileURLString: record["fileURLString"] as? String,
            sourceAppBundleID: record["sourceAppBundleID"] as? String,
            sourceAppName: record["sourceAppName"] as? String,
            deviceID: record["deviceID"] as? String ?? "Remote",
            deviceName: record["deviceName"] as? String ?? "iCloud Device",
            createdAt: record["createdAt"] as? Date ?? Date(),
            updatedAt: record["updatedAt"] as? Date ?? Date(),
            isPinned: (record["isPinned"] as? Int ?? 0) == 1,
            isDeleted: (record["isDeleted"] as? Int ?? 0) == 1
        )
    }

    // MARK: - Private CloudKit Helpers

    private func ensureZoneExists(in database: CKDatabase) async throws {
        let zone = CKRecordZone(zoneID: Self.zoneID)
        _ = try await database.save(zone)
    }

    private func fetchZoneRecords(from database: CKDatabase) async throws -> ([ClipItem], [ClipActionRule]) {
        var items: [ClipItem] = []
        var rules: [ClipActionRule] = []
        let decoder = JSONDecoder()

        var currentToken: CKServerChangeToken? = nil
        var moreComing = true

        while moreComing {
            let changes = try await database.recordZoneChanges(
                inZoneWith: Self.zoneID,
                since: currentToken
            )

            for (_, result) in changes.modificationResultsByID {
                guard case .success(let modification) = result else { continue }
                let record = modification.record
                if record.recordType == Self.clipItemRecordType,
                   let item = Self.clipItem(from: record) {
                    items.append(item)
                } else if record.recordType == Self.actionRuleRecordType,
                          let uuid = UUID(uuidString: record.recordID.recordName),
                          let name = record["name"] as? String,
                          let pattern = record["pattern"] as? String,
                          let commandsData = record["commandsData"] as? Data,
                          let commands = try? decoder.decode([ClipActionCommand].self, from: commandsData) {
                    rules.append(
                        ClipActionRule(
                            id: uuid,
                            name: name,
                            pattern: pattern,
                            isCaseSensitive: (record["isCaseSensitive"] as? Int ?? 0) == 1,
                            isEnabled: (record["isEnabled"] as? Int ?? 1) == 1,
                            autoTrigger: (record["autoTrigger"] as? Int ?? 0) == 1,
                            commands: commands,
                            updatedAt: record["updatedAt"] as? Date ?? Date()
                        )
                    )
                }
            }

            currentToken = changes.changeToken
            moreComing = changes.moreComing
        }

        return (items, rules)
    }

    private func pushClipItems(_ items: [ClipItem], to database: CKDatabase) async throws {
        var records: [CKRecord] = []
        var tempURLs: [URL] = []
        defer {
            for url in tempURLs {
                try? FileManager.default.removeItem(at: url)
            }
        }

        for item in items {
            let (record, urls) = try Self.record(from: item)
            records.append(record)
            tempURLs.append(contentsOf: urls)
        }

        _ = try await database.modifyRecords(saving: records, deleting: [], savePolicy: .changedKeys)
    }

    private func pushActionRules(_ rules: [ClipActionRule], to database: CKDatabase) async throws {
        let encoder = JSONEncoder()
        let records: [CKRecord] = try rules.map { rule in
            let recordID = CKRecord.ID(recordName: rule.id.uuidString, zoneID: Self.zoneID)
            let record = CKRecord(recordType: Self.actionRuleRecordType, recordID: recordID)
            record["name"] = rule.name
            record["pattern"] = rule.pattern
            record["isCaseSensitive"] = rule.isCaseSensitive ? 1 : 0
            record["isEnabled"] = rule.isEnabled ? 1 : 0
            record["autoTrigger"] = rule.autoTrigger ? 1 : 0
            record["commandsData"] = try encoder.encode(rule.commands)
            record["updatedAt"] = rule.updatedAt
            return record
        }
        _ = try await database.modifyRecords(saving: records, deleting: [], savePolicy: .changedKeys)
    }
}
