import AppKit

/// Watches for wake-from-sleep and clamps/restores the soundbar volume, which
/// is the core problem this app solves: after wake the bar can otherwise jump
/// to 100% and blast at full volume.
@MainActor
final class WakeGuard {
    private let controller: VolumeController
    private let keyTap: MediaKeyTap
    private let audioMonitor: AudioOutputMonitor
    private let hdmiAudioReset: HDMIAudioReset
    private var observer: NSObjectProtocol?

    /// The reset is often delayed by the HDMI handshake settling, so we re-check
    /// several times after wake rather than once.
    private let recheckDelays: [Duration] = [.zero, .milliseconds(1500), .seconds(4), .seconds(8)]

    init(controller: VolumeController, keyTap: MediaKeyTap, audioMonitor: AudioOutputMonitor,
         hdmiAudioReset: HDMIAudioReset) {
        self.controller = controller
        self.keyTap = keyTap
        self.audioMonitor = audioMonitor
        self.hdmiAudioReset = hdmiAudioReset
    }

    func start() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleWake()
            }
        }
    }

    func stop() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observer = nil
    }

    private func handleWake() {
        // Taps frequently die across sleep; rebuild before anything else.
        keyTap.reinstall()
        // The output device may have changed across sleep; re-evaluate so the
        // capture gate is correct.
        audioMonitor.refresh()
        // HDMI audio often comes back silent after wake; restart the stream
        // even if the device didn't visibly reappear.
        hdmiAudioReset.scheduleReset()

        Task { [weak self] in
            guard let self else { return }
            for delay in self.recheckDelays {
                if delay != .zero {
                    try? await Task.sleep(for: delay)
                }
                await self.controller.enforceCapNow()
            }
        }
    }
}
