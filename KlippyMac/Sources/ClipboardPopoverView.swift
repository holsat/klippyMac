import AppKit
import KlippyCore
import SwiftUI

struct ClipboardPopoverView: View {
    @Bindable var store: ClipboardHistoryStore
    let monitor: MacClipboardMonitor
    let syncService: CloudSyncService
    let backupService: iCloudBackupService
    let onClose: (() -> Void)?
    let onOpenSettings: () -> Void

    @State private var searchQuery = ""
    @State private var selectedFilter: ClipFilter = .all
    @State private var selectedID: UUID?
    @State private var editingItem: ClipItem?
    @State private var qrItem: ClipItem?
    @State private var actionItem: ClipItem?

    @FocusState private var searchFocused: Bool

    private var items: [ClipItem] {
        store.filteredItems(query: searchQuery, filter: selectedFilter)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            filterBar
            Divider()
            itemList
            Divider()
            footerBar
        }
        .frame(width: 440, height: 520)
        .background(.ultraThickMaterial)
        .task {
            selectedID = items.first?.id
            DispatchQueue.main.async {
                searchFocused = true
            }
        }
        .onChange(of: items) { _, newItems in
            if let selectedID, newItems.contains(where: { $0.id == selectedID }) {
                return
            }
            selectedID = newItems.first?.id
        }
        .sheet(item: $editingItem) { item in
            ClipEditorSheet(item: item) { newText in
                store.updateText(id: item.id, newText: newText)
                if let updated = store.visibleItems.first(where: { $0.id == item.id }) {
                    monitor.copyToClipboard(updated, autoPaste: false)
                }
            }
        }
        .sheet(item: $qrItem) { item in
            QRCodeSheet(item: item)
        }
        .sheet(item: $actionItem) { item in
            ActionRunnerSheet(item: item, rules: store.actionRules) { output in
                monitor.copyPlainText(output)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search clipboard history…", text: $searchQuery)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let selected = selectedItem {
                        selectAndCopy(selected)
                    }
                }
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            Text("\(items.count)")
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.15))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ClipFilter.allCases) { filter in
                    Button {
                        selectedFilter = filter
                    } label: {
                        Text(filter.rawValue)
                            .font(.caption.weight(selectedFilter == filter ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(selectedFilter == filter ? Color.accentColor : Color.secondary.opacity(0.12))
                            .foregroundStyle(selectedFilter == filter ? Color.white : Color.primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    private var itemList: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView(
                    searchQuery.isEmpty ? "Clipboard History Empty" : "No Matches",
                    systemImage: "clipboard",
                    description: Text(searchQuery.isEmpty
                        ? "Copy text, links, files, or images to see them here."
                        : "Try a different search term or filter.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selectedID) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            ClipItemRow(
                                item: item,
                                shortcutNumber: index < 9 ? index + 1 : nil,
                                isSelected: selectedID == item.id,
                                onSelect: { selectAndCopy(item) },
                                onTogglePin: { store.togglePin(id: item.id) },
                                onEdit: { editingItem = item },
                                onQRCode: { qrItem = item },
                                onActions: { actionItem = item },
                                onDelete: { store.delete(id: item.id) }
                            )
                            .tag(item.id)
                            .id(item.id)
                        }
                    }
                    .listStyle(.plain)
                    .onKeyPress(.upArrow) {
                        moveSelection(by: -1, proxy: proxy)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        moveSelection(by: 1, proxy: proxy)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        if let selected = selectedItem {
                            selectAndCopy(selected)
                            return .handled
                        }
                        return .ignored
                    }
                }
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    await syncService.syncNow(with: store)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: syncIconName)
                        .symbolEffect(.pulse, isActive: syncService.status == .syncing)
                    Text(syncService.status.displayText)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Sync with iCloud now")

            Spacer()

            Menu {
                Button("Clear Unpinned History") {
                    store.clearHistory(keepPinned: true)
                }
                Button("Clear All History (Including Pinned)", role: .destructive) {
                    store.clearHistory(keepPinned: false)
                }
                Divider()
                Button("Back Up to iCloud Now") {
                    _ = backupService.createBackup(from: store)
                }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 28)
            .help("Clear history or create backup")

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .help("Klippy Settings")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .help("Quit Klippy")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var selectedItem: ClipItem? {
        guard let selectedID else { return items.first }
        return items.first(where: { $0.id == selectedID }) ?? items.first
    }

    private var syncIconName: String {
        switch syncService.status {
        case .syncing: return "icloud.and.arrow.up.and.down"
        case .synced: return "checkmark.icloud"
        case .unavailable, .error: return "exclamationmark.icloud"
        case .idle: return "icloud"
        }
    }

    private func selectAndCopy(_ item: ClipItem) {
        monitor.copyToClipboard(item, autoPaste: store.settings.autoPasteOnSelect)
        onClose?()
    }

    private func moveSelection(by delta: Int, proxy: ScrollViewProxy) {
        guard !items.isEmpty else { return }
        let currentIndex = items.firstIndex(where: { $0.id == selectedID }) ?? 0
        let nextIndex = max(0, min(items.count - 1, currentIndex + delta))
        let nextID = items[nextIndex].id
        selectedID = nextID
        proxy.scrollTo(nextID, anchor: .center)
    }
}

private struct ClipItemRow: View {
    let item: ClipItem
    let shortcutNumber: Int?
    let isSelected: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onEdit: () -> Void
    let onQRCode: () -> Void
    let onActions: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            thumbnailOrIcon

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Text(item.previewText)
                        .font(.system(.callout))
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    if let app = item.sourceAppName {
                        Text(app)
                    }
                    if item.deviceID != DeviceInfo.currentDeviceID {
                        Label(item.deviceName, systemImage: "iphone")
                    }
                    Text(item.updatedAt, style: .relative)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if isHovering || isSelected {
                HStack(spacing: 4) {
                    iconButton("pin", active: item.isPinned, help: "Pin/Unpin", action: onTogglePin)
                    if item.contentType != .image {
                        iconButton("pencil", active: false, help: "Edit", action: onEdit)
                        iconButton("qrcode", active: false, help: "QR Code", action: onQRCode)
                        iconButton("bolt.fill", active: false, help: "Actions", action: onActions)
                    }
                    iconButton("trash", active: false, help: "Delete", action: onDelete)
                }
            } else if let shortcutNumber {
                Text("⌘\(shortcutNumber)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .onTapGesture(count: 2) {
            onSelect()
        }
        .onTapGesture {
            onSelect()
        }
        .contextMenu {
            Button("Copy to Clipboard", action: onSelect)
            Button(item.isPinned ? "Unpin" : "Pin", action: onTogglePin)
            if item.contentType != .image {
                Button("Edit…", action: onEdit)
                Button("Show QR Code…", action: onQRCode)
                Button("Run Action…", action: onActions)
            }
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }

    @ViewBuilder
    private var thumbnailOrIcon: some View {
        if item.contentType == .image, let data = item.imageData, let nsImage = NSImage(data: data) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            Image(systemName: iconName)
                .font(.title3)
                .foregroundStyle(iconColor)
                .frame(width: 32, height: 32)
                .background(iconColor.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var iconName: String {
        switch item.contentType {
        case .text: return "doc.text"
        case .richText: return "doc.richtext"
        case .url: return "link"
        case .image: return "photo"
        case .fileURL: return "folder"
        }
    }

    private var iconColor: Color {
        switch item.contentType {
        case .text: return .blue
        case .richText: return .indigo
        case .url: return .teal
        case .image: return .purple
        case .fileURL: return .orange
        }
    }

    private func iconButton(_ systemName: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: active ? "\(systemName).fill" : systemName)
                .font(.caption)
                .foregroundStyle(active ? .orange : .secondary)
                .frame(width: 22, height: 22)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
