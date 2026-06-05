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
    private(set) lazy var wakeGuard = WakeGuard(controller: controller, keyTap: keyTap, audioMonitor: audioMonitor)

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

        // Only capture volume keys while the soundbar is the active output.
        audioMonitor.onChange = { [weak keyTap] active in
            keyTap?.captureEnabled = active
        }
        audioMonitor.start()
        keyTap.captureEnabled = audioMonitor.isSoundbarActive

        if !keyTap.start() {
            // Not yet trusted — prompt; the watchdog/menu will start it once
            // permission is granted.
            keyTap.requestAccessibilityPermission()
            retryTapUntilTrusted()
        }

        wakeGuard.start()
        Task { await controller.refreshFromDevice() }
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
        MenuBarExtra {
            MenuContent(controller: AppServices.shared.controller,
                        keyTap: AppServices.shared.keyTap,
                        audioMonitor: AppServices.shared.audioMonitor)
        } label: {
            Image(systemName: "hifispeaker.fill")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppServices.shared.start()
    }
}
