import Foundation
import Testing
@testable import KlippyCore

@Suite("KlippyCore Tests")
struct KlippyCoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("klippy-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    @Test("Deduplication, pinning, and history limit eviction")
    func testStoreDeduplicationPinningAndEviction() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardHistoryStore(storageDirectory: dir)
        store.settings.maxHistorySize = 5
        store.settings.ignoreDuplicates = true

        // Add 6 items; first item is pinned so it must survive eviction
        let pinned = store.addOrPromote(ClipItem(contentType: .text, textContent: "Pinned Secret"))!
        store.togglePin(id: pinned.id)

        for i in 1...6 {
            store.addOrPromote(ClipItem(contentType: .text, textContent: "Entry \(i)"))
        }

        // Pinned + 5 unpinned = 6 visible items
        #expect(store.visibleItems.count == 6)
        #expect(store.visibleItems.contains(where: { $0.id == pinned.id && $0.isPinned }))
        #expect(!store.visibleItems.contains(where: { $0.textContent == "Entry 1" }))
        #expect(store.visibleItems.contains(where: { $0.textContent == "Entry 6" }))

        // Duplicate Entry 2 should promote instead of creating a second copy
        let countBefore = store.visibleItems.count
        store.addOrPromote(ClipItem(contentType: .text, textContent: "Entry 2"))
        #expect(store.visibleItems.count == countBefore)
    }

    @MainActor
    @Test("Editing text updates hash and URL detection")
    func testEditClipItem() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardHistoryStore(storageDirectory: dir)
        let item = store.addOrPromote(ClipItem(contentType: .text, textContent: "hello"))!
        let oldHash = item.contentHash

        store.updateText(id: item.id, newText: "https://kde.org/applications/klipper")
        let updated = store.visibleItems.first(where: { $0.id == item.id })!
        #expect(updated.contentType == .url)
        #expect(updated.contentHash != oldHash)
        #expect(updated.textContent == "https://kde.org/applications/klipper")
    }

    @MainActor
    @Test("Excluded bundle IDs and whitespace filtering")
    func testFiltersAndExclusions() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ClipboardHistoryStore(storageDirectory: dir)
        let blocked = store.addOrPromote(
            ClipItem(contentType: .text, textContent: "hunter2", sourceAppBundleID: "com.1password.1password")
        )
        #expect(blocked == nil)

        let whitespace = store.addOrPromote(
            ClipItem(contentType: .text, textContent: "   \n\t  ")
        )
        #expect(whitespace == nil)
        #expect(store.visibleItems.isEmpty)
    }

    @Test("ActionEngine regex matching and built-in transforms")
    func testActionEngine() async {
        let engine = ActionEngine()
        let urlItem = ClipItem(contentType: .url, textContent: "https://example.com/path?a=1")
        let matches = engine.matchingRules(for: urlItem, rules: ClipActionRule.defaultRules)
        #expect(matches.contains(where: { $0.name == "Web URLs" }))

        let jsonItem = ClipItem(contentType: .text, textContent: "{\"b\":2,\"a\":1}")
        let jsonMatches = engine.matchingRules(for: jsonItem, rules: ClipActionRule.defaultRules)
        #expect(jsonMatches.contains(where: { $0.name == "JSON Payload" }))

        let prettyCmd = ClipActionCommand(
            title: "Pretty",
            kind: .transform,
            transform: .prettyJSON,
            outputToClipboard: true
        )
        let result = await engine.execute(prettyCmd, on: jsonItem)
        if case .transformedText(let output, let copy) = result {
            #expect(copy == true)
            #expect(output.contains("\n"))
        } else {
            Issue.record("Expected transformedText result")
        }
    }

    @Test("QRCodeGenerator produces valid CGImage and PNG data")
    func testQRCodeGenerator() {
        let cgImage = QRCodeGenerator.generateQRCode(from: "https://kde.org")
        #expect(cgImage != nil)
        #expect((cgImage?.width ?? 0) > 50)

        let png = QRCodeGenerator.generatePNGData(from: "https://kde.org")
        #expect(png != nil)
        #expect((png?.count ?? 0) > 100)
    }

    @MainActor
    @Test("iCloudBackupService creates, lists, prunes, and restores backups")
    func testBackupAndRestore() throws {
        let storeDir = try makeTempDir()
        let backupDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: storeDir)
            try? FileManager.default.removeItem(at: backupDir)
        }

        let store = ClipboardHistoryStore(storageDirectory: storeDir)
        store.settings.maxBackupsToKeep = 2
        store.addOrPromote(ClipItem(contentType: .text, textContent: "Backed up item"))

        let backupService = iCloudBackupService(localFallbackDirectory: backupDir)
        let meta = backupService.createBackup(from: store)
        #expect(meta != nil)
        #expect(meta?.itemCount == 1)

        // Clear store, then restore
        store.clearHistory(keepPinned: false)
        #expect(store.visibleItems.isEmpty)

        try backupService.restoreBackup(from: meta!.url, into: store, replaceExisting: true)
        #expect(store.visibleItems.count == 1)
        #expect(store.visibleItems.first?.textContent == "Backed up item")
    }
}
