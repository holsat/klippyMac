import AppKit
import KlippyCore
import SwiftUI

@main
struct KlippyMacApp: App {
    @State private var store: ClipboardHistoryStore
    @State private var monitor: MacClipboardMonitor
    @State private var syncService: CloudSyncService
    @State private var backupService: iCloudBackupService
    @State private var hudController = FloatingHUDController()
    @State private var hotkeyManager = GlobalHotkeyManager()
    @State private var hasBootstrapped = false

    @Environment(\.openWindow) private var openWindow

    init() {
        let store = ClipboardHistoryStore()
        let monitor = MacClipboardMonitor(store: store)
        let syncService = CloudSyncService()
        let backupService = iCloudBackupService()

        _store = State(initialValue: store)
        _monitor = State(initialValue: monitor)
        _syncService = State(initialValue: syncService)
        _backupService = State(initialValue: backupService)
    }

    var body: some Scene {
        MenuBarExtra {
            ClipboardPopoverView(
                store: store,
                monitor: monitor,
                syncService: syncService,
                backupService: backupService,
                onClose: nil,
                onOpenSettings: {
                    openWindow(id: "settings")
                    NSApp.activate(ignoringOtherApps: true)
                }
            )
            .onAppear {
                bootstrapIfNeeded()
            }
        } label: {
            Image(systemName: "clipboard")
                .onAppear {
                    bootstrapIfNeeded()
                }
        }
        .menuBarExtraStyle(.window)

        Window("Klippy Settings", id: "settings") {
            MacSettingsView(
                store: store,
                syncService: syncService,
                backupService: backupService
            )
        }
        .windowResizability(.contentSize)
    }

    private func bootstrapIfNeeded() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        monitor.start()
        backupService.performAutoBackupIfNeeded(store: store)

        store.onItemsChanged = { changedItems in
            Task {
                await syncService.pushItems(changedItems, enabled: store.settings.syncEnabled)
            }
        }

        hotkeyManager.onToggleHistoryHUD = {
            hudController.toggle(atMouseCursor: store.settings.popupAtMouseCursor) {
                ClipboardPopoverView(
                    store: store,
                    monitor: monitor,
                    syncService: syncService,
                    backupService: backupService,
                    onClose: { hudController.close() },
                    onOpenSettings: {
                        hudController.close()
                        openWindow(id: "settings")
                        NSApp.activate(ignoringOtherApps: true)
                    }
                )
            }
        }

        hotkeyManager.onTriggerActions = {
            hudController.show(atMouseCursor: store.settings.popupAtMouseCursor) {
                if let latest = store.chronologicalItems.first {
                    ActionRunnerSheet(item: latest, rules: store.actionRules) { output in
                        monitor.copyPlainText(output)
                    }
                } else {
                    ClipboardPopoverView(
                        store: store,
                        monitor: monitor,
                        syncService: syncService,
                        backupService: backupService,
                        onClose: { hudController.close() },
                        onOpenSettings: {
                            hudController.close()
                            openWindow(id: "settings")
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    )
                }
            }
        }

        hotkeyManager.registerDefaults()

        Task {
            await syncService.ensureSubscriptions()
            await syncService.syncNow(with: store)
        }
    }
}
