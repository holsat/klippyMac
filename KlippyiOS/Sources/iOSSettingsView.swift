import KlippyCore
import SwiftUI

struct iOSSettingsView: View {
    @Bindable var store: ClipboardHistoryStore
    let syncService: CloudSyncService
    @Bindable var backupService: iCloudBackupService

    @State private var restoreAlertMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Clipboard History") {
                    Stepper(
                        "Max history: \(store.settings.maxHistorySize)",
                        value: $store.settings.maxHistorySize,
                        in: 10...2048,
                        step: 10
                    )
                    Toggle("Ignore duplicates", isOn: $store.settings.ignoreDuplicates)
                    Toggle("Ignore whitespace-only", isOn: $store.settings.ignoreWhitespaceOnly)
                    Toggle("Ignore images", isOn: $store.settings.ignoreImages)

                    Button("Clear Unpinned History", role: .destructive) {
                        store.clearHistory(keepPinned: true)
                    }
                }

                Section("iCloud Sync (Mac ↔ iPhone)") {
                    Toggle("Sync via iCloud", isOn: $store.settings.syncEnabled)
                    LabeledContent("Status", value: syncService.status.displayText)
                    Button("Sync Now") {
                        Task { await syncService.syncNow(with: store) }
                    }
                    .disabled(!store.settings.syncEnabled || syncService.status == .syncing)
                }

                Section("iCloud Drive Backup") {
                    Toggle("Automatic backups", isOn: $store.settings.autoBackupEnabled)
                    Picker("Interval", selection: $store.settings.backupIntervalHours) {
                        Text("Every 6 hours").tag(6)
                        Text("Every 12 hours").tag(12)
                        Text("Daily").tag(24)
                        Text("Every 3 days").tag(72)
                    }
                    Button("Back Up Now") {
                        _ = backupService.createBackup(from: store)
                    }
                }

                Section("Available Backups (\(backupService.backups.count))") {
                    if backupService.backups.isEmpty {
                        Text("No backups yet")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(backupService.backups) { backup in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(backup.createdAt, style: .date) + Text(" ") + Text(backup.createdAt, style: .time)
                                Text("\(backup.itemCount) items • \(backup.deviceName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("Merge Restore") {
                                        restore(backup.url, replace: false)
                                    }
                                    .buttonStyle(.bordered)
                                    Button("Replace Restore", role: .destructive) {
                                        restore(backup.url, replace: true)
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .font(.caption)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Action Rules") {
                    ForEach($store.actionRules) { $rule in
                        Toggle(rule.name, isOn: $rule.isEnabled)
                    }
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                backupService.refreshBackups()
            }
            .alert("Backup Restore", isPresented: Binding(
                get: { restoreAlertMessage != nil },
                set: { if !$0 { restoreAlertMessage = nil } }
            )) {
                Button("OK") { restoreAlertMessage = nil }
            } message: {
                Text(restoreAlertMessage ?? "")
            }
        }
    }

    private func restore(_ url: URL, replace: Bool) {
        do {
            try backupService.restoreBackup(from: url, into: store, replaceExisting: replace)
            restoreAlertMessage = "Restored backup successfully."
        } catch {
            restoreAlertMessage = "Restore failed: \(error.localizedDescription)"
        }
    }
}
