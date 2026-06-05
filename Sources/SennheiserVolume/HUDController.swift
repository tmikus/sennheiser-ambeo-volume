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
    /// Bumped on every show(); lets an in-flight fade-out detect that a newer
    /// show happened and abort, so pressing a key mid-fade keeps the HUD up.
    private var generation = 0

    /// Supplies the current output device name shown on the HUD.
    var nameProvider: (() -> String)?

    private let displayDuration: Duration = .milliseconds(1200)

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: HUDView.size),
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
    func show(volume: Int, muted: Bool, cap: Int) {
        model.volume = volume
        model.cap = cap
        model.muted = muted
        if let name = nameProvider?() { model.name = name }

        generation &+= 1
        let gen = generation

        positionPanel()
        // Cancel any in-flight fade-out animation and snap fully opaque. Driving
        // alphaValue through the animator with zero duration removes the running
        // animation; a plain assignment alone can be overwritten by it.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.displayDuration)
            guard !Task.isCancelled else { return }
            self.fadeOut(generation: gen)
        }
    }

    private func positionPanel() {
        guard let screen = activeScreen() else { return }
        // visibleFrame excludes the menu bar, so its top edge sits just below it.
        let area = screen.visibleFrame
        let size = panel.frame.size
        let rightGap: CGFloat = 12
        let topGap: CGFloat = 8
        // Top-right, near the clock / Control Center, matching macOS Tahoe.
        let x = area.maxX - size.width - rightGap
        let y = area.maxY - size.height - topGap
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    /// The screen the user is currently looking at: the one containing the
    /// mouse, falling back to the main screen.
    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    private func fadeOut(generation gen: Int) {
        // A newer show() may have arrived between the dismiss timer firing and
        // here; if so, leave the HUD visible.
        guard gen == generation else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Only hide if no show() happened during the fade.
                guard gen == self.generation else { return }
                self.panel.orderOut(nil)
            }
        }
    }
}
