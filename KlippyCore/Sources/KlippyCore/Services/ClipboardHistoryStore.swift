import Foundation
import Observation

/// Filter categories for searching and browsing clipboard history.
public enum ClipFilter: String, CaseIterable, Sendable, Identifiable {
    case all = "All"
    case pinned = "Pinned"
    case text = "Text"
    case links = "Links"
    case images = "Images"
    case files = "Files"

    public var id: String { rawValue }
}

/// Codable snapshot used for iCloud Drive backups and local export/import.
public struct KlippyBackupSnapshot: Codable, Sendable {
    public var version: Int
    public var createdAt: Date
    public var deviceName: String
    public var items: [ClipItem]
    public var actionRules: [ClipActionRule]
    public var settings: KlippySettings

    public init(
        version: Int = 1,
        createdAt: Date = Date(),
        deviceName: String = DeviceInfo.currentDeviceName,
        items: [ClipItem],
        actionRules: [ClipActionRule],
        settings: KlippySettings
    ) {
        self.version = version
        self.createdAt = createdAt
        self.deviceName = deviceName
        self.items = items
        self.actionRules = actionRules
        self.settings = settings
    }
}

/// Central observable store for clipboard history, action rules, and settings.
@MainActor
@Observable
public final class ClipboardHistoryStore {
    public private(set) var allItems: [ClipItem] = []
    public var actionRules: [ClipActionRule] = ClipActionRule.defaultRules {
        didSet { persist() }
    }
    public var settings: KlippySettings = KlippySettings() {
        didSet {
            enforceHistoryLimit()
            persist()
        }
    }

    /// Optional callback invoked whenever local items change so CloudSyncService can push deltas.
    public var onItemsChanged: (([ClipItem]) -> Void)?

    private let storageURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(storageDirectory: URL? = nil) {
        let baseDir = storageDirectory ?? Self.defaultStorageDirectory()
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.storageURL = baseDir.appendingPathComponent("klippy_store.json")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        load()
    }

    public static func defaultStorageDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Klippy", isDirectory: true)
    }

    /// Active (non-deleted) items sorted with pinned items first or by recency.
    public var visibleItems: [ClipItem] {
        allItems
            .filter { !$0.isDeleted }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned && !rhs.isPinned
                }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    /// Non-deleted items sorted strictly by most recently copied/updated (ignoring pin grouping).
    public var chronologicalItems: [ClipItem] {
        allItems
            .filter { !$0.isDeleted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func filteredItems(query: String, filter: ClipFilter) -> [ClipItem] {
        let base = visibleItems.filter { item in
            switch filter {
            case .all:
                return true
            case .pinned:
                return item.isPinned
            case .text:
                return item.contentType == .text || item.contentType == .richText
            case .links:
                return item.contentType == .url
            case .images:
                return item.contentType == .image
            case .files:
                return item.contentType == .fileURL
            }
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }

        return base.filter { item in
            if let text = item.textContent, text.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            if let path = item.fileURLString, path.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            if let app = item.sourceAppName, app.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            if item.deviceName.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            return false
        }
    }

    /// Adds a new clipboard item or promotes an existing duplicate, respecting Klipper filters.
    @discardableResult
    public func addOrPromote(_ candidate: ClipItem) -> ClipItem? {
        if let bundleID = candidate.sourceAppBundleID,
           settings.excludedBundleIDs.contains(bundleID) {
            return nil
        }

        if settings.ignoreImages && candidate.contentType == .image {
            return nil
        }

        if settings.ignoreWhitespaceOnly,
           candidate.contentType == .text || candidate.contentType == .richText,
           let text = candidate.textContent,
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }

        var changedItems: [ClipItem] = []
        let resultItem: ClipItem

        if settings.ignoreDuplicates,
           let existingIndex = allItems.firstIndex(where: { !$0.isDeleted && $0.contentHash == candidate.contentHash }) {
            var existing = allItems[existingIndex]
            existing.updatedAt = Date()
            existing.deviceID = candidate.deviceID
            existing.deviceName = candidate.deviceName
            if let app = candidate.sourceAppName {
                existing.sourceAppName = app
                existing.sourceAppBundleID = candidate.sourceAppBundleID
            }
            allItems[existingIndex] = existing
            resultItem = existing
            changedItems.append(existing)
        } else {
            allItems.insert(candidate, at: 0)
            resultItem = candidate
            changedItems.append(candidate)
        }

        let evicted = enforceHistoryLimit()
        changedItems.append(contentsOf: evicted)
        persist()
        onItemsChanged?(changedItems)
        return resultItem
    }

    public func togglePin(id: UUID) {
        guard let index = allItems.firstIndex(where: { $0.id == id && !$0.isDeleted }) else { return }
        allItems[index].isPinned.toggle()
        allItems[index].updatedAt = Date()
        let updated = allItems[index]
        persist()
        onItemsChanged?([updated])
    }

    public func updateText(id: UUID, newText: String) {
        guard let index = allItems.firstIndex(where: { $0.id == id && !$0.isDeleted }) else { return }
        allItems[index].textContent = newText
        if let url = URL(string: newText.trimmingCharacters(in: .whitespacesAndNewlines)),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            allItems[index].contentType = .url
        } else if allItems[index].contentType == .url {
            allItems[index].contentType = .text
        }
        allItems[index].refreshHashAndTimestamp()
        let updated = allItems[index]
        persist()
        onItemsChanged?([updated])
    }

    public func delete(id: UUID) {
        guard let index = allItems.firstIndex(where: { $0.id == id && !$0.isDeleted }) else { return }
        allItems[index].isDeleted = true
        allItems[index].isPinned = false
        allItems[index].updatedAt = Date()
        let deleted = allItems[index]
        persist()
        onItemsChanged?([deleted])
    }

    public func clearHistory(keepPinned: Bool = true) {
        let now = Date()
        var changed: [ClipItem] = []
        for index in allItems.indices {
            if allItems[index].isDeleted { continue }
            if keepPinned && allItems[index].isPinned { continue }
            allItems[index].isDeleted = true
            allItems[index].isPinned = false
            allItems[index].updatedAt = now
            changed.append(allItems[index])
        }
        persist()
        if !changed.isEmpty {
            onItemsChanged?(changed)
        }
    }

    /// Merges remote items from CloudKit using last-writer-wins by `updatedAt`.
    public func mergeRemoteItems(_ remoteItems: [ClipItem]) {
        guard !remoteItems.isEmpty else { return }
        var byID = Dictionary(uniqueKeysWithValues: allItems.map { ($0.id, $0) })
        var didChange = false

        for remote in remoteItems {
            if let local = byID[remote.id] {
                if remote.updatedAt > local.updatedAt {
                    byID[remote.id] = remote
                    didChange = true
                }
            } else if !remote.isDeleted {
                byID[remote.id] = remote
                didChange = true
            }
        }

        if didChange {
            allItems = Array(byID.values)
            _ = enforceHistoryLimit()
            persist()
        }
    }

    public func mergeRemoteRules(_ remoteRules: [ClipActionRule]) {
        guard !remoteRules.isEmpty else { return }
        var byID = Dictionary(uniqueKeysWithValues: actionRules.map { ($0.id, $0) })
        var didChange = false

        for remote in remoteRules {
            if let local = byID[remote.id] {
                if remote.updatedAt > local.updatedAt {
                    byID[remote.id] = remote
                    didChange = true
                }
            } else {
                byID[remote.id] = remote
                didChange = true
            }
        }

        if didChange {
            actionRules = Array(byID.values).sorted { $0.name < $1.name }
            persist()
        }
    }

    public func exportSnapshot() -> KlippyBackupSnapshot {
        KlippyBackupSnapshot(
            items: allItems.filter { !$0.isDeleted },
            actionRules: actionRules,
            settings: settings
        )
    }

    public func restoreSnapshot(_ snapshot: KlippyBackupSnapshot, replaceExisting: Bool) {
        if replaceExisting {
            allItems = snapshot.items
            actionRules = snapshot.actionRules.isEmpty ? ClipActionRule.defaultRules : snapshot.actionRules
            settings = snapshot.settings
        } else {
            mergeRemoteItems(snapshot.items)
            mergeRemoteRules(snapshot.actionRules)
        }
        persist()
        onItemsChanged?(allItems.filter { !$0.isDeleted })
    }

    @discardableResult
    private func enforceHistoryLimit() -> [ClipItem] {
        let limit = settings.maxHistorySize
        let unpinnedActive = allItems
            .filter { !$0.isDeleted && !$0.isPinned }
            .sorted { $0.updatedAt > $1.updatedAt }

        guard unpinnedActive.count > limit else { return [] }
        let overflowIDs = Set(unpinnedActive.dropFirst(limit).map(\.id))
        let now = Date()
        var evicted: [ClipItem] = []

        for index in allItems.indices where overflowIDs.contains(allItems[index].id) {
            allItems[index].isDeleted = true
            allItems[index].updatedAt = now
            evicted.append(allItems[index])
        }
        return evicted
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let snapshot = try decoder.decode(KlippyBackupSnapshot.self, from: data)
            self.allItems = snapshot.items
            self.actionRules = snapshot.actionRules.isEmpty ? ClipActionRule.defaultRules : snapshot.actionRules
            self.settings = snapshot.settings
        } catch {
            // Preserve defaults if store file is unreadable.
        }
    }

    private func persist() {
        let snapshot = KlippyBackupSnapshot(
            items: allItems,
            actionRules: actionRules,
            settings: settings
        )
        do {
            let data = try encoder.encode(snapshot)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            // Best-effort local persistence.
        }
    }
}
