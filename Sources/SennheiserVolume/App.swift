import SwiftUI
import AppKit

/// Wires together and owns the long-lived services. Created once.
@MainActor
final class AppServices {
    static let shared = AppServices()

    let controller = VolumeController()
    let keyTap = MediaKeyTap()
    let hud = HUDController()
    let audioMonitor = AudioOutputMonitor()
    let hdmiAudioReset = HDMIAudioReset()
    private(set) lazy var wakeGuard = WakeGuard(controller: controller, keyTap: keyTap, audioMonitor: audioMonitor,
                                                hdmiAudioReset: hdmiAudioReset)

    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true

        controller.hud = hud
        hud.nameProvider = { [weak audioMonitor] in
            audioMonitor?.outputName ?? "Speaker"
        }
        keyTap.onAction = { [weak controller] action in
            controller?.handle(action)
        }

        // Only capture volume keys — and keep state reconciled with the device —
        // while the soundbar is the active output.
        audioMonitor.onChange = { [weak keyTap, weak controller] active in
            keyTap?.captureEnabled = active
            controller?.setSoundbarActive(active)
        }
        audioMonitor.start()
        let soundbarActive = audioMonitor.isSoundbarActive
        keyTap.captureEnabled = soundbarActive
        controller.setSoundbarActive(soundbarActive)

        if !keyTap.start() {
            // Not yet trusted — prompt; the watchdog/menu will start it once
            // permission is granted.
            keyTap.requestAccessibilityPermission()
            retryTapUntilTrusted()
        }

        hdmiAudioReset.start()
        wakeGuard.start()
        // Initial device read is driven by setSoundbarActive above when the
        // soundbar is the active output.
    }

    /// Poll for Accessibility trust after first launch and install the tap as
    /// soon as it's granted (avoids requiring a relaunch).
    private func retryTapUntilTrusted() {
        Task { [weak self] in
            for _ in 0..<120 { // up to ~2 minutes
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if self.keyTap.start() { return }
            }
        }
    }
}

@main
struct AmbeoVolumeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The menu-bar item and its popover/menu are managed in AppDelegate via
        // a plain NSStatusItem (so we can tell left- from right-click). This
        // empty Settings scene just satisfies the App's scene requirement.
        // (SwiftUI.Settings is qualified to avoid clashing with our own
        // Settings type.)
        SwiftUI.Settings { EmptyView() }
    }
}

/// Manages the menu-bar status item: left-click opens the controls popover,
/// right-click (or control-click) shows a context menu with Quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppServices.shared.start()
        setupStatusItem()
        setupPopover()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "hifispeaker.fill", accessibilityDescription: "Ambeo Volume")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        // Let the HUD center itself under the menu-bar icon, like the system
        // volume popup.
        AppServices.shared.hud.anchorProvider = { [weak item] in
            guard let button = item?.button, let window = button.window else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil))
        }
    }

    private func setupPopover() {
        popover.behavior = .transient
        popover.animates = true
        let content = MenuContent(controller: AppServices.shared.controller,
                                  keyTap: AppServices.shared.keyTap,
                                  audioMonitor: AppServices.shared.audioMonitor,
                                  hdmiAudioReset: AppServices.shared.hdmiAudioReset)
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true

        if isRightClick {
            showContextMenu(from: sender)
        } else {
            togglePopover(from: sender)
        }
    }

    private func togglePopover(from sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu(from sender: NSStatusBarButton) {
        if popover.isShown { popover.performClose(nil) }

        let menu = NSMenu()
        let quit = NSMenuItem(title: "Quit Ambeo Volume",
                              action: #selector(quit),
                              keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        // Pop the menu up just below the status item without permanently
        // assigning statusItem.menu (which would hijack left-clicks too).
        let origin = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: origin, in: sender)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
