import KlippyCore
import SwiftUI

@main
struct KlippyiOSApp: App {
    @State private var store: ClipboardHistoryStore
    @State private var monitor: iOSClipboardMonitor
    @State private var syncService: CloudSyncService
    @State private var backupService: iCloudBackupService
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = ClipboardHistoryStore()
        let monitor = iOSClipboardMonitor(store: store)
        let syncService = CloudSyncService()
        let backupService = iCloudBackupService()

        _store = State(initialValue: store)
        _monitor = State(initialValue: monitor)
        _syncService = State(initialValue: syncService)
        _backupService = State(initialValue: backupService)
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                iOSHistoryView(
                    store: store,
                    monitor: monitor,
                    syncService: syncService
                )
                .tabItem {
                    Label("History", systemImage: "clipboard")
                }

                iOSSettingsView(
                    store: store,
                    syncService: syncService,
                    backupService: backupService
                )
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    monitor.captureIfChanged()
                    backupService.performAutoBackupIfNeeded(store: store)
                    Task {
                        await syncService.ensureSubscriptions()
                        await syncService.syncNow(with: store)
                    }
                }
            }
            .task {
                store.onItemsChanged = { changedItems in
                    Task {
                        await syncService.pushItems(changedItems, enabled: store.settings.syncEnabled)
                    }
                }
                await syncService.ensureSubscriptions()
                await syncService.syncNow(with: store)
            }
        }
    }
}
