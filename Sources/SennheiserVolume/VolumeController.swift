import AppKit
import Observation

/// The brain. Owns the optimistic volume/mute state, applies the safety cap,
/// drives the HUD, and coalesces network sends to the soundbar.
@MainActor
@Observable
final class VolumeController {
    /// Current (optimistic) volume shown to the user, 0...100.
    private(set) var volume: Int
    private(set) var isMuted: Bool = false
    /// Whether the last device interaction succeeded.
    private(set) var isReachable: Bool = true

    @ObservationIgnored private var client: AmbeoClient
    @ObservationIgnored private let settings = Settings.shared
    @ObservationIgnored private var debouncer: VolumeDebouncer!
    @ObservationIgnored var hud: HUDController?

    var maxVolumeCap: Int { settings.maxVolumeCap }

    init() {
        self.volume = min(Settings.shared.maxVolumeCap, clampPercent(Settings.shared.lastUserVolume))
        self.client = AmbeoClient(host: Settings.shared.host)
        self.debouncer = VolumeDebouncer { [weak self] value in
            await self?.pushVolume(value)
        }
    }

    /// Rebuild the client to pick up a changed host from settings.
    func reloadHost() {
        client = AmbeoClient(host: settings.host)
        Task { await refreshFromDevice() }
    }

    // MARK: - Key actions

    func handle(_ action: MediaKeyAction) {
        switch action {
        case .volumeUp(let fine):
            adjust(by: fine ? settings.fineStep : settings.coarseStep)
        case .volumeDown(let fine):
            adjust(by: -(fine ? settings.fineStep : settings.coarseStep))
        case .toggleMute:
            toggleMute()
        }
    }

    private func adjust(by delta: Int) {
        let newValue = clampToCap(volume + delta)
        volume = newValue
        isMuted = false
        settings.lastUserVolume = newValue
        hud?.show(volume: newValue, muted: false, cap: settings.maxVolumeCap)
        debouncer.set(newValue)
    }

    func setVolumeFromUI(_ value: Int) {
        let newValue = clampToCap(value)
        volume = newValue
        settings.lastUserVolume = newValue
        debouncer.set(newValue)
    }

    private func toggleMute() {
        let newMuted = !isMuted
        isMuted = newMuted
        hud?.show(volume: volume, muted: newMuted, cap: settings.maxVolumeCap)
        Task { await pushMute(newMuted) }
    }

    // MARK: - Network

    private func pushVolume(_ value: Int) async {
        do {
            try await client.setVolume(clampToCap(value))
            isReachable = true
        } catch {
            isReachable = false
        }
    }

    private func pushMute(_ muted: Bool) async {
        do {
            try await client.setMute(muted)
            isReachable = true
        } catch {
            isReachable = false
        }
    }

    /// Pull the current state from the device into the UI (no writes).
    func refreshFromDevice() async {
        do {
            let v = try await client.getVolume()
            let m = try await client.getMute()
            volume = v
            isMuted = m
            isReachable = true
        } catch {
            isReachable = false
        }
    }

    // MARK: - Safety / wake recovery

    /// Force the device to a capped, known-good volume. Returns the device's
    /// pre-correction reading (nil if unreachable), so the wake guard can log
    /// whether a blast was averted.
    @discardableResult
    func enforceCapNow() async -> Int? {
        do {
            let current = try await client.getVolume()
            isReachable = true
            let target = clampToCap(settings.lastUserVolume)
            if current > settings.maxVolumeCap || current != target {
                try await client.setVolume(target)
                volume = target
            } else {
                volume = current
            }
            return current
        } catch {
            isReachable = false
            return nil
        }
    }

    // MARK: - Helpers

    private func clampToCap(_ value: Int) -> Int {
        min(settings.maxVolumeCap, clampPercent(value))
    }
}
