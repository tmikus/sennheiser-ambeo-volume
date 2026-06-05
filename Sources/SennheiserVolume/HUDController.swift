import AppKit
import SwiftUI

/// Manages a single reusable, non-activating floating panel that replaces the
/// native volume HUD we swallow. Click-through, shows over full-screen apps,
/// never steals focus, auto-dismisses with a fade.
@MainActor
final class HUDController {
    private let model = HUDModel()
    private let panel: NSPanel
    private var dismissTask: Task<Void, Never>?

    private let displayDuration: Duration = .milliseconds(1200)

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let hosting = NSHostingView(rootView: HUDView(model: model))
        hosting.frame = panel.contentLayoutRect
        panel.contentView = hosting
    }

    /// Show (or refresh) the HUD with the given state, restarting the dismiss
    /// timer.
    func show(volume: Int, muted: Bool) {
        model.volume = volume
        model.muted = muted

        positionPanel()
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.displayDuration)
            guard !Task.isCancelled else { return }
            self.fadeOut()
        }
    }

    private func positionPanel() {
        guard let screen = NSScreen.main else { return }
        let frame = screen.frame
        let size = panel.frame.size
        let x = frame.midX - size.width / 2
        // Bottom-center, matching the macOS HUD's vertical placement.
        let y = frame.minY + frame.height * 0.12
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func fadeOut() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            panel.animator().alphaValue = 0
        } completionHandler: { [weak panel] in
            MainActor.assumeIsolated {
                panel?.orderOut(nil)
            }
        }
    }
}
