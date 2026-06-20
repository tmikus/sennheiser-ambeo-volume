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

    /// Supplies the menu-bar icon's frame in screen coordinates, so the HUD can
    /// be centered under it like the system volume popup. Nil falls back to the
    /// top-right of the active screen.
    var anchorProvider: (() -> NSRect?)?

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
        let size = panel.frame.size
        let topGap: CGFloat = 8

        // Preferred: centered just below the menu-bar icon, like the system HUD.
        if let anchor = anchorProvider?(), let screen = screen(containing: anchor) {
            let area = screen.visibleFrame
            let centeredX = anchor.midX - size.width / 2
            // Keep it on-screen if the icon sits near a screen edge.
            let x = min(max(centeredX, area.minX + 8), area.maxX - size.width - 8)
            // Position below the icon, but clamp to the visible frame so the HUD
            // is never clipped off the top. In a full-screen app the menu bar
            // (and its status item) slides up off the screen, so the anchor sits
            // above the top edge and would otherwise push the HUD off-screen;
            // visibleFrame then spans the whole display, landing it near the top.
            let preferredY = anchor.minY - topGap - size.height
            let y = min(max(preferredY, area.minY + 8), area.maxY - size.height - topGap)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            return
        }

        // Fallback: top-right of the active screen.
        guard let screen = activeScreen() else { return }
        let area = screen.visibleFrame
        let x = area.maxX - size.width - 12
        let y = area.maxY - size.height - topGap
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func screen(containing rect: NSRect) -> NSScreen? {
        NSScreen.screens.first { $0.frame.intersects(rect) } ?? NSScreen.main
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
