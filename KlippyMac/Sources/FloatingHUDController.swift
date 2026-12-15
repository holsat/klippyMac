import AppKit
import SwiftUI

/// Borderless floating HUD panel that appears at the mouse cursor or screen center on Cmd+Shift+V.
@MainActor
public final class FloatingHUDController {
    private var panel: NSPanel?

    public init() {}

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func toggle<Content: View>(atMouseCursor: Bool, @ViewBuilder content: () -> Content) {
        if let panel, panel.isVisible {
            close()
            return
        }
        show(atMouseCursor: atMouseCursor, content: content)
    }

    public func show<Content: View>(atMouseCursor: Bool, @ViewBuilder content: () -> Content) {
        if panel == nil {
            let newPanel = KeyablePanel(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 520),
                styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            newPanel.titleVisibility = .hidden
            newPanel.titlebarAppearsTransparent = true
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            newPanel.isMovableByWindowBackground = true
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = true
            self.panel = newPanel
        }

        guard let panel else { return }
        let hostingView = NSHostingView(rootView: content())
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(x: 0, y: 0, width: 440, height: 520)
        panel.contentView = hostingView

        position(panel: panel, atMouseCursor: atMouseCursor)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func close() {
        panel?.orderOut(nil)
    }

    private func position(panel: NSPanel, atMouseCursor: Bool) {
        let size = panel.frame.size
        if atMouseCursor {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

            var x = mouse.x - size.width / 2
            var y = mouse.y - size.height - 12

            x = max(visible.minX + 12, min(x, visible.maxX - size.width - 12))
            if y < visible.minY + 12 {
                y = min(mouse.y + 16, visible.maxY - size.height - 12)
            }
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.midX - size.width / 2
            let y = visible.midY - size.height / 2
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
