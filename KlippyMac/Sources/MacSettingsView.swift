import AppKit
import ApplicationServices
import KlippyCore
import SwiftUI
import UniformTypeIdentifiers

struct MacSettingsView: View {
    @Bindable var store: ClipboardHistoryStore
    let syncService: CloudSyncService
    @Bindable var backupService: iCloudBackupService

    var body: some View {
        TabView {
            GeneralSettingsTab(store: store)
                .tabItem {
                    Label("General", systemImage: "slider.horizontal.3")
                }

            ActionRulesSettingsTab(store: store)
                .tabItem {
                    Label("Actions", systemImage: "bolt.fill")
                }

            ExcludedAppsSettingsTab(store: store)
                .tabItem {
                    Label("Excluded Apps", systemImage: "hand.raised.fill")
                }

            SyncAndBackupSettingsTab(
                store: store,
                syncService: syncService,
                backupService: backupService
            )
            .tabItem {
                Label("iCloud Sync & Backup", systemImage: "icloud")
            }
        }
        .frame(width: 620, height: 480)
    }
}

private struct GeneralSettingsTab: View {
    @Bindable var store: ClipboardHistoryStore
    @State private var hasAccessibility = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section("Clipboard History") {
                Stepper(
                    "Maximum history size: \(store.settings.maxHistorySize)",
                    value: $store.settings.maxHistorySize,
                    in: 10...2048,
                    step: 10
                )
                Toggle("Ignore duplicate entries (move to top)", isOn: $store.settings.ignoreDuplicates)
                Toggle("Prevent empty clipboard", isOn: $store.settings.preventEmptyClipboard)
                Toggle("Ignore whitespace-only text", isOn: $store.settings.ignoreWhitespaceOnly)
                Toggle("Ignore images", isOn: $store.settings.ignoreImages)
                Toggle("Ignore concealed/password manager items", isOn: $store.settings.ignoreConcealedContent)
            }

            Section("Behavior & Shortcuts") {
                Toggle("Open floating popup at mouse cursor (⌘⇧V)", isOn: $store.settings.popupAtMouseCursor)
                Toggle("Automatically show actions when regex matches", isOn: $store.settings.showActionsAutomatically)
                Toggle("Auto-paste into active app on selection", isOn: $store.settings.autoPasteOnSelect)

                if store.settings.autoPasteOnSelect && !hasAccessibility {
                    HStack {
                        Text("Auto-paste requires Accessibility permission.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Grant Permission…") {
                            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                            AXIsProcessTrustedWithOptions(options)
                            hasAccessibility = AXIsProcessTrusted()
                        }
                    }
                }

                LabeledContent("Global Shortcuts") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("⌘⇧V — Toggle History HUD")
                        Text("⌘⇧A — Actions for Current Clipboard")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ActionRulesSettingsTab: View {
    @Bindable var store: ClipboardHistoryStore
    @State private var selectedRuleID: UUID?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selectedRuleID) {
                    ForEach($store.actionRules) { $rule in
                        HStack {
                            Toggle("", isOn: $rule.isEnabled)
                                .labelsHidden()
                            VStack(alignment: .leading) {
                                Text(rule.name)
                                    .font(.callout.weight(.medium))
                                Text(rule.pattern)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .tag(rule.id)
                    }
                }
                Divider()
                HStack {
                    Button {
                        let newRule = ClipActionRule(
                            name: "New Rule",
                            pattern: ".*",
                            commands: [
                                ClipActionCommand(
                                    title: "Trim Whitespace",
                                    kind: .transform,
                                    transform: .trimWhitespace,
                                    outputToClipboard: true
                                )
                            ]
                        )
                        store.actionRules.append(newRule)
                        selectedRuleID = newRule.id
                    } label: {
                        Image(systemName: "plus")
                    }
                    Button {
                        if let id = selectedRuleID {
                            store.actionRules.removeAll { $0.id == id }
                            selectedRuleID = store.actionRules.first?.id
                        }
                    } label: {
                        Image(systemName: "minus")
                    }
                    .disabled(selectedRuleID == nil)
                    Spacer()
                }
                .padding(8)
            }
            .frame(minWidth: 220, maxWidth: 250)

            if let index = store.actionRules.firstIndex(where: { $0.id == selectedRuleID }) {
                RuleDetailEditor(rule: $store.actionRules[index])
            } else {
                ContentUnavailableView(
                    "Select an Action Rule",
                    systemImage: "bolt.fill",
                    description: Text("Configure Klipper-style regex patterns and commands.")
                )
            }
        }
        .onAppear {
            if selectedRuleID == nil {
                selectedRuleID = store.actionRules.first?.id
            }
        }
    }
}

private struct RuleDetailEditor: View {
    @Binding var rule: ClipActionRule

    var body: some View {
        Form {
            Section("Regex Rule") {
                TextField("Rule Name", text: $rule.name)
                TextField("Regular Expression", text: $rule.pattern)
                    .font(.system(.body, design: .monospaced))
                Toggle("Case Sensitive", isOn: $rule.isCaseSensitive)
                Toggle("Auto-trigger Actions Popup", isOn: $rule.autoTrigger)
            }

            Section("Commands") {
                ForEach($rule.commands) { $command in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("Command Title", text: $command.title)
                            Picker("Kind", selection: $command.kind) {
                                Text("Open URL").tag(ClipActionKind.openURL)
                                Text("Shell Command").tag(ClipActionKind.shellCommand)
                                Text("Text Transform").tag(ClipActionKind.transform)
                                Text("Copy Template").tag(ClipActionKind.copyTemplate)
                            }
                            .labelsHidden()
                            .frame(width: 140)
                        }

                        if command.kind == .transform {
                            Picker("Transform", selection: Binding(
                                get: { command.transform ?? .trimWhitespace },
                                set: { command.transform = $0 }
                            )) {
                                ForEach(TextTransform.allCases) { t in
                                    Text(t.rawValue).tag(t)
                                }
                            }
                        } else {
                            TextField("Template (%s = clipboard text)", text: $command.commandTemplate)
                                .font(.system(.caption, design: .monospaced))
                        }

                        Toggle("Copy output to clipboard", isOn: $command.outputToClipboard)
                            .font(.caption)
                    }
                    .padding(.vertical, 4)
                }

                Button("Add Command") {
                    rule.commands.append(
                        ClipActionCommand(
                            title: "Run Command",
                            kind: .shellCommand,
                            commandTemplate: "echo %s",
                            outputToClipboard: true
                        )
                    )
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: rule) { _, _ in
            rule.updatedAt = Date()
        }
    }
}

private struct ExcludedAppsSettingsTab: View {
    @Bindable var store: ClipboardHistoryStore
    @State private var newBundleID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Clipboard changes from these Bundle IDs will be ignored (useful for password managers).")
                .font(.callout)
                .foregroundStyle(.secondary)

            List {
                ForEach(store.settings.excludedBundleIDs, id: \.self) { bundleID in
                    HStack {
                        Text(bundleID)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            store.settings.excludedBundleIDs.removeAll { $0 == bundleID }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                TextField("com.example.app", text: $newBundleID)
                    .textFieldStyle(.roundedBorder)
                Button("Add") {
                    let trimmed = newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !store.settings.excludedBundleIDs.contains(trimmed) {
                        store.settings.excludedBundleIDs.append(trimmed)
                        newBundleID = ""
                    }
                }
                .disabled(newBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
    }
}

private struct SyncAndBackupSettingsTab: View {
    @Bindable var store: ClipboardHistoryStore
    let syncService: CloudSyncService
    @Bindable var backupService: iCloudBackupService

    @State private var restoreAlertMessage: String?

    var body: some View {
        Form {
            Section("iPhone & Mac Sync (CloudKit)") {
                Toggle("Sync clipboard history & rules via iCloud", isOn: $store.settings.syncEnabled)
                LabeledContent("Status") {
                    Text(syncService.status.displayText)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Sync Now") {
                        Task {
                            await syncService.syncNow(with: store)
                        }
                    }
                    .disabled(!store.settings.syncEnabled || syncService.status == .syncing)
                }
            }

            Section("iCloud Drive Backup") {
                Toggle("Automatic scheduled backups", isOn: $store.settings.autoBackupEnabled)
                Picker("Backup Interval", selection: $store.settings.backupIntervalHours) {
                    Text("Every 6 hours").tag(6)
                    Text("Every 12 hours").tag(12)
                    Text("Daily (24 hours)").tag(24)
                    Text("Every 3 days").tag(72)
                }
                Stepper(
                    "Keep last \(store.settings.maxBackupsToKeep) backups",
                    value: $store.settings.maxBackupsToKeep,
                    in: 1...50
                )

                LabeledContent("Destination") {
                    Text(backupService.isiCloudDriveAvailable ? "iCloud Drive (Documents/Backups)" : "Local Application Support (iCloud Drive unavailable in unsigned build)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Back Up Now") {
                        _ = backupService.createBackup(from: store)
                    }
                    Button("Export File…") {
                        exportBackupFile()
                    }
                    Button("Import File…") {
                        importBackupFile()
                    }
                }
            }

            Section("Available Backups (\(backupService.backups.count))") {
                if backupService.backups.isEmpty {
                    Text("No backups created yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(backupService.backups) { backup in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(backup.createdAt, style: .date) + Text(" ") + Text(backup.createdAt, style: .time)
                                Text("\(backup.itemCount) items • \(backup.deviceName) • \(ByteCountFormatter.string(fromByteCount: backup.fileSizeBytes, countStyle: .file))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Menu("Restore") {
                                Button("Merge with Current History") {
                                    restore(backup.url, replace: false)
                                }
                                Button("Replace Current History", role: .destructive) {
                                    restore(backup.url, replace: true)
                                }
                            }
                            Button(role: .destructive) {
                                backupService.deleteBackup(backup)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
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

    private func restore(_ url: URL, replace: Bool) {
        do {
            try backupService.restoreBackup(from: url, into: store, replaceExisting: replace)
            restoreAlertMessage = "Successfully restored clipboard backup."
        } catch {
            restoreAlertMessage = "Restore failed: \(error.localizedDescription)"
        }
    }

    private func exportBackupFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "klippy-export.\(iCloudBackupService.backupFileExtension)"
        if panel.runModal() == .OK, let url = panel.url {
            try? backupService.exportBackup(from: store, to: url)
        }
    }

    private func importBackupFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: iCloudBackupService.backupFileExtension) ?? .json]
        if panel.runModal() == .OK, let url = panel.url {
            restore(url, replace: false)
        }
    }
}
