import Foundation
import KlippyCore
import Observation
import UIKit

/// Captures `UIPasteboard.general` on iOS and copies selected history items back to the pasteboard.
@MainActor
@Observable
public final class iOSClipboardMonitor {
    public private(set) var lastCapturedItem: ClipItem?
    private let store: ClipboardHistoryStore
    private var lastChangeCount: Int

    public init(store: ClipboardHistoryStore) {
        self.store = store
        self.lastChangeCount = UIPasteboard.general.changeCount
    }

    public func captureIfChanged() {
        let pasteboard = UIPasteboard.general
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        if let url = pasteboard.url {
            let item = ClipItem(
                contentType: .url,
                textContent: url.absoluteString,
                sourceAppName: "iOS Clipboard"
            )
            lastCapturedItem = store.addOrPromote(item)
            return
        }

        if let text = pasteboard.string {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let isURL = URL(string: trimmed)?.scheme?.lowercased().hasPrefix("http") == true
            let item = ClipItem(
                contentType: isURL ? .url : .text,
                textContent: text,
                sourceAppName: "iOS Clipboard"
            )
            lastCapturedItem = store.addOrPromote(item)
            return
        }

        if !store.settings.ignoreImages,
           let image = pasteboard.image,
           let pngData = image.pngData() {
            let item = ClipItem(
                contentType: .image,
                imageData: pngData,
                sourceAppName: "iOS Clipboard"
            )
            lastCapturedItem = store.addOrPromote(item)
        }
    }

    public func copyToClipboard(_ item: ClipItem) {
        let pasteboard = UIPasteboard.general

        switch item.contentType {
        case .text, .richText, .url:
            if let text = item.textContent {
                pasteboard.string = text
            }
        case .image:
            if let data = item.imageData, let image = UIImage(data: data) {
                pasteboard.image = image
            }
        case .fileURL:
            if let path = item.fileURLString {
                pasteboard.string = path
            }
        }

        lastChangeCount = pasteboard.changeCount
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }

    public func copyPlainText(_ text: String) {
        let pasteboard = UIPasteboard.general
        pasteboard.string = text
        lastChangeCount = pasteboard.changeCount

        let item = ClipItem(
            contentType: URL(string: text)?.scheme?.lowercased().hasPrefix("http") == true ? .url : .text,
            textContent: text,
            sourceAppName: "Klippy"
        )
        lastCapturedItem = store.addOrPromote(item)
    }
}
