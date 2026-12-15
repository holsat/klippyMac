import AppKit
import KlippyCore
import SwiftUI

@main
struct KlippyMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Klippy Settings", id: "settings") {
            MacSettingsView(
                store: appDelegate.store,
                syncService: appDelegate.syncService,
                backupService: appDelegate.backupService
            )
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = ClipboardHistoryStore()
    lazy var monitor = MacClipboardMonitor(store: store)
    let syncService = CloudSyncService()
    let backupService = iCloudBackupService()
    let hudController = FloatingHUDController()
    let hotkeyManager = GlobalHotkeyManager()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBarItem()
        monitor.start()
        backupService.performAutoBackupIfNeeded(store: store)

        store.onItemsChanged = { [weak self] changedItems in
            guard let self else { return }
            Task {
                await self.syncService.pushItems(changedItems, enabled: self.store.settings.syncEnabled)
            }
        }

        hotkeyManager.onToggleHistoryHUD = { [weak self] in
            self?.toggleHUD()
        }

        hotkeyManager.onTriggerActions = { [weak self] in
            self?.showActionsHUD()
        }

        hotkeyManager.registerDefaults()

        Task {
            await syncService.ensureSubscriptions()
            await syncService.syncNow(with: store)
        }
    }

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "Klippy")
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        self.statusItem = item

        let popover = NSPopover()
        popover.contentSize = NSSize(width: 440, height: 520)
        popover.behavior = .transient
        popover.animates = true
        self.popover = popover
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
            return
        }

        let contentView = ClipboardPopoverView(
            store: store,
            monitor: monitor,
            syncService: syncService,
            backupService: backupService,
            onClose: { [weak popover] in popover?.performClose(nil) },
            onOpenSettings: { [weak self, weak popover] in
                popover?.performClose(nil)
                self?.openSettingsWindow()
            }
        )
        let hosting = NSHostingController(rootView: contentView)
        hosting.sizingOptions = []
        popover.contentViewController = hosting
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func toggleHUD() {
        hudController.toggle(atMouseCursor: store.settings.popupAtMouseCursor) {
            ClipboardPopoverView(
                store: store,
                monitor: monitor,
                syncService: syncService,
                backupService: backupService,
                onClose: { [weak self] in self?.hudController.close() },
                onOpenSettings: { [weak self] in
                    self?.hudController.close()
                    self?.openSettingsWindow()
                }
            )
        }
    }

    private func showActionsHUD() {
        hudController.show(atMouseCursor: store.settings.popupAtMouseCursor) {
            if let latest = store.chronologicalItems.first {
                ActionRunnerSheet(item: latest, rules: store.actionRules) { [weak self] output in
                    self?.monitor.copyPlainText(output)
                }
            } else {
                ClipboardPopoverView(
                    store: store,
                    monitor: monitor,
                    syncService: syncService,
                    backupService: backupService,
                    onClose: { [weak self] in self?.hudController.close() },
                    onOpenSettings: { [weak self] in
                        self?.hudController.close()
                        self?.openSettingsWindow()
                    }
                )
            }
        }
    }

    private func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.title == "Klippy Settings" {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(
            rootView: MacSettingsView(
                store: store,
                syncService: syncService,
                backupService: backupService
            )
        )
        let window = NSWindow(contentViewController: hosting)
        window.title = "Klippy Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
}
