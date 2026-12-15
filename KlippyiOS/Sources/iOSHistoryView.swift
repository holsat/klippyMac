import KlippyCore
import SwiftUI
import UIKit

struct iOSHistoryView: View {
    @Bindable var store: ClipboardHistoryStore
    let monitor: iOSClipboardMonitor
    let syncService: CloudSyncService

    @State private var searchQuery = ""
    @State private var selectedFilter: ClipFilter = .all
    @State private var editingItem: ClipItem?
    @State private var qrItem: ClipItem?
    @State private var actionItem: ClipItem?
    @State private var copiedToastText: String?

    private var items: [ClipItem] {
        store.filteredItems(query: searchQuery, filter: selectedFilter)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                List {
                    if items.isEmpty {
                        ContentUnavailableView(
                            searchQuery.isEmpty ? "No Clipboard Items" : "No Matches",
                            systemImage: "clipboard",
                            description: Text("Copy something on your iPhone or Mac to sync via iCloud.")
                        )
                    } else {
                        ForEach(items) { item in
                            iOSClipRow(item: item)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    monitor.copyToClipboard(item)
                                    showCopiedToast("Copied to iPhone clipboard")
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        store.togglePin(id: item.id)
                                    } label: {
                                        Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin")
                                    }
                                    .tint(.orange)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        store.delete(id: item.id)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    if item.contentType != .image {
                                        Button {
                                            editingItem = item
                                        } label: {
                                            Label("Edit", systemImage: "pencil")
                                        }
                                        .tint(.blue)
                                    }
                                }
                                .contextMenu {
                                    Button {
                                        monitor.copyToClipboard(item)
                                        showCopiedToast("Copied to clipboard")
                                    } label: {
                                        Label("Copy", systemImage: "doc.on.doc")
                                    }
                                    Button {
                                        store.togglePin(id: item.id)
                                    } label: {
                                        Label(item.isPinned ? "Unpin" : "Pin", systemImage: "pin")
                                    }
                                    if item.contentType != .image {
                                        Button {
                                            editingItem = item
                                        } label: {
                                            Label("Edit", systemImage: "pencil")
                                        }
                                        Button {
                                            qrItem = item
                                        } label: {
                                            Label("Show QR Code", systemImage: "qrcode")
                                        }
                                        Button {
                                            actionItem = item
                                        } label: {
                                            Label("Run Action", systemImage: "bolt.fill")
                                        }
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        store.delete(id: item.id)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    monitor.captureIfChanged()
                    await syncService.syncNow(with: store)
                }
            }
            .navigationTitle("Klippy")
            .searchable(text: $searchQuery, prompt: "Search clipboard history")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await syncService.syncNow(with: store) }
                    } label: {
                        Image(systemName: syncService.status == .syncing ? "icloud.and.arrow.up.and.down" : "icloud")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        monitor.captureIfChanged()
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let copiedToastText {
                    Text(copiedToastText)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .shadow(radius: 4)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(item: $editingItem) { item in
                iOSEditSheet(item: item) { newText in
                    store.updateText(id: item.id, newText: newText)
                }
            }
            .sheet(item: $qrItem) { item in
                iOSQRCodeSheet(item: item)
            }
            .sheet(item: $actionItem) { item in
                iOSActionSheet(item: item, rules: store.actionRules) { output in
                    monitor.copyPlainText(output)
                    showCopiedToast("Copied action result")
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ClipFilter.allCases) { filter in
                    Button {
                        selectedFilter = filter
                    } label: {
                        Text(filter.rawValue)
                            .font(.subheadline.weight(selectedFilter == filter ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(selectedFilter == filter ? Color.accentColor : Color.secondary.opacity(0.14))
                            .foregroundStyle(selectedFilter == filter ? Color.white : Color.primary)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func showCopiedToast(_ text: String) {
        withAnimation {
            copiedToastText = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation {
                if copiedToastText == text {
                    copiedToastText = nil
                }
            }
        }
    }
}

private struct iOSClipRow: View {
    let item: ClipItem

    var body: some View {
        HStack(spacing: 12) {
            if item.contentType == .image, let data = item.imageData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: iconName)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    Text(item.previewText)
                        .font(.body)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    Text(item.deviceName)
                    Text("•")
                    Text(item.updatedAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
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
}

private struct iOSEditSheet: View {
    let item: ClipItem
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(item: ClipItem, onSave: @escaping (String) -> Void) {
        self.item = item
        self.onSave = onSave
        self._text = State(initialValue: item.textContent ?? item.fileURLString ?? "")
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .padding()
                .navigationTitle("Edit Entry")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            onSave(text)
                            dismiss()
                        }
                    }
                }
        }
    }
}

private struct iOSQRCodeSheet: View {
    let item: ClipItem
    @Environment(\.dismiss) private var dismiss

    private var payload: String {
        item.textContent ?? item.fileURLString ?? ""
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let cgImage = QRCodeGenerator.generateQRCode(from: payload, scale: 12) {
                    Image(decorative: cgImage, scale: 1.0)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 240, height: 240)
                        .padding(16)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .shadow(radius: 4)
                } else {
                    ContentUnavailableView("No QR Payload", systemImage: "qrcode")
                }

                Text(item.previewText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .navigationTitle("QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct iOSActionSheet: View {
    let item: ClipItem
    let rules: [ClipActionRule]
    let onCopyOutput: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private let engine = ActionEngine()

    private var matchingRules: [ClipActionRule] {
        engine.matchingRules(for: item, rules: rules)
    }

    var body: some View {
        NavigationStack {
            List {
                if !matchingRules.isEmpty {
                    ForEach(matchingRules) { rule in
                        Section("Matched: \(rule.name)") {
                            ForEach(rule.commands.filter { $0.kind != .shellCommand }) { command in
                                Button(command.title) {
                                    run(command)
                                }
                            }
                        }
                    }
                }

                Section("Text Transforms") {
                    ForEach(TextTransform.allCases) { transform in
                        Button(transform.rawValue) {
                            run(ClipActionCommand(
                                title: transform.rawValue,
                                kind: .transform,
                                transform: transform,
                                outputToClipboard: true
                            ))
                        }
                    }
                }
            }
            .navigationTitle("Klippy Actions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func run(_ command: ClipActionCommand) {
        Task {
            let result = await engine.execute(command, on: item)
            await MainActor.run {
                switch result {
                case .transformedText(let output, _):
                    onCopyOutput(output)
                    dismiss()
                case .openURL(let url):
                    openURL(url)
                    dismiss()
                case .shellOutput, .failed:
                    break
                }
            }
        }
    }
}
