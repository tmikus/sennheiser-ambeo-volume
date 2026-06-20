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

    /// Background task that keeps `volume` reconciled with the device while the
    /// soundbar is the active output.
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    /// How often to re-read the device's true volume in the background.
    @ObservationIgnored private let syncInterval: Duration = .seconds(10)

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

    // MARK: - Background sync

    /// Start or stop background reconciliation. While the soundbar is the active
    /// output we re-read its true volume periodically, so a relative key press
    /// always adjusts from reality rather than a cache the device may have
    /// drifted away from (it resets itself and can be changed from its own
    /// remote). Without this, a single press could leap from the real volume
    /// straight to the cap.
    func setSoundbarActive(_ active: Bool) {
        syncTask?.cancel()
        syncTask = nil
        guard active else { return }
        syncTask = Task { [weak self] in
            guard let self else { return }
            // Reconcile immediately on becoming active, then keep polling.
            await self.reconcileFromDevice()
            while !Task.isCancelled {
                try? await Task.sleep(for: self.syncInterval)
                guard !Task.isCancelled else { break }
                await self.reconcileFromDevice()
            }
        }
    }

    /// Pull the device's current state into the optimistic cache, but only when
    /// no user change is in flight — a key press always wins over a background
    /// read, both before and after the network round-trip.
    private func reconcileFromDevice() async {
        guard debouncer.isIdle else { return }
        do {
            let v = try await client.getVolume()
            let m = try await client.getMute()
            guard debouncer.isIdle else { return }
            volume = v
            isMuted = m
            isReachable = true
        } catch {
            isReachable = false
        }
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
