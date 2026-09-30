import CoreAudio
import Foundation
import os

/// Works around a macOS 27 bug where HDMI audio to the soundbar goes silent
/// after wake or a re-plug: CoreAudio keeps playing into the device, but nothing
/// reaches the bar (and some players stall). Changing the device's sample rate
/// makes macOS restart the HDMI audio stream, which brings sound back — the same
/// effect as re-plugging the cable. So whenever the soundbar (re)appears we
/// switch it to another rate and straight back.
@MainActor
final class HDMIAudioReset {
    /// After wake the HDMI device is torn down and recreated a few times while
    /// the link settles, so wait for the device list to go quiet first.
    private let settleDelay: Duration = .seconds(4)
    /// How long to hold the temporary rate before restoring the original.
    private let holdDelay: Duration = .milliseconds(1500)
    /// Temporary rates to switch to, in order of preference.
    private let alternateRates: [Float64] = [48_000, 44_100, 96_000]
    /// NSLog output isn't retained in the unified log; this shows up in Console
    /// and `log show`, so you can confirm a reset fired after wake.
    private let log = Logger(subsystem: "uk.mikus.SennheiserVolume", category: "HDMIAudioReset")

    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private var devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    /// Soundbar devices present at the last device-list change; a new ID means
    /// the bar (re)appeared.
    private var knownDevices: Set<AudioDeviceID> = []
    private var settleTask: Task<Void, Never>?
    /// Resets are serialized and never cancelled, so one can't mistake another's
    /// temporary rate for the rate to restore.
    private var resetTask: Task<Void, Never>?
    /// Original rates (by device UID) of resets cut short by the device
    /// vanishing, so its replacement is restored to the user's rate rather than
    /// left on the temporary one.
    private var unrestoredRates: [String: Float64] = [:]

    func start() {
        knownDevices = Set(Self.soundbarHDMIDevices())
        installListener()
        // Also reset at launch: harmless when audio is fine, and it makes
        // relaunching the app a fix.
        scheduleReset()
    }

    func stop() {
        if let block = listenerBlock {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &devicesAddress,
                DispatchQueue.main,
                block
            )
        }
        listenerBlock = nil
        settleTask?.cancel()
        settleTask = nil
    }

    /// Reset once the device list has been quiet for `settleDelay`.
    func scheduleReset() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.settleDelay)
            guard !Task.isCancelled else { return }
            self.settleTask = nil
            self.resetNow()
        }
    }

    /// Reset right away (queued behind any reset already in progress).
    func resetNow() {
        let previous = resetTask
        resetTask = Task { [weak self] in
            await previous?.value
            await self?.performReset()
        }
    }

    private func installListener() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // CoreAudio invokes this on the queue we registered (main).
            MainActor.assumeIsolated {
                self?.devicesChanged()
            }
        }
        listenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            DispatchQueue.main,
            block
        )
    }

    private func devicesChanged() {
        let current = Set(Self.soundbarHDMIDevices())
        let appeared = !current.subtracting(knownDevices).isEmpty
        knownDevices = current
        // Keep pushing the reset back while the list is still churning.
        if appeared || settleTask != nil {
            scheduleReset()
        }
    }

    private func performReset() async {
        for device in Self.soundbarHDMIDevices() {
            guard let current = Self.nominalSampleRate(device) else { continue }
            let uid = AudioOutputMonitor.stringProperty(device, kAudioDevicePropertyDeviceUID) ?? "\(device)"
            let original = unrestoredRates[uid] ?? current

            // If an earlier reset left the device on a temporary rate, switching
            // back is itself the rate change we need.
            if current == original {
                guard let alternate = alternateRates.first(where: {
                    $0 != current && Self.supportsSampleRate(device, $0)
                }) else { continue }
                guard Self.setNominalSampleRate(device, alternate) else {
                    log.error("Couldn't switch device \(device) to \(Int(alternate)) Hz")
                    continue
                }
                unrestoredRates[uid] = original
                try? await Task.sleep(for: holdDelay)
            }

            if Self.setNominalSampleRate(device, original) {
                unrestoredRates[uid] = nil
                log.notice("Restarted HDMI audio stream on device \(device) at \(Int(original)) Hz")
            } else {
                // Usually the device vanished mid-reset; its replacement
                // triggers another reset.
                log.error("Couldn't restore device \(device) to \(Int(original)) Hz")
            }
        }
    }

    // MARK: - CoreAudio helpers

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    /// All HDMI output devices that look like the soundbar.
    private static func soundbarHDMIDevices() -> [AudioDeviceID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        ids = Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))

        return ids.filter { id in
            guard transportType(id) == kAudioDeviceTransportTypeHDMI else { return false }
            let name = AudioOutputMonitor.stringProperty(id, kAudioObjectPropertyName) ?? ""
            let manufacturer = AudioOutputMonitor.stringProperty(id, kAudioObjectPropertyManufacturer) ?? ""
            return AudioOutputMonitor.looksLikeSoundbar(name: name, manufacturer: manufacturer)
        }
    }

    private static func transportType(_ device: AudioDeviceID) -> UInt32? {
        var address = address(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func nominalSampleRate(_ device: AudioDeviceID) -> Float64? {
        var address = address(kAudioDevicePropertyNominalSampleRate)
        var value: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func setNominalSampleRate(_ device: AudioDeviceID, _ rate: Float64) -> Bool {
        var address = address(kAudioDevicePropertyNominalSampleRate)
        var value = rate
        return AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &value
        ) == noErr
    }

    private static func supportsSampleRate(_ device: AudioDeviceID, _ rate: Float64) -> Bool {
        var address = address(kAudioDevicePropertyAvailableNominalSampleRates)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else { return false }
        var ranges = [AudioValueRange](
            repeating: AudioValueRange(),
            count: Int(size) / MemoryLayout<AudioValueRange>.size
        )
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &ranges) == noErr else { return false }
        return ranges.contains { $0.mMinimum <= rate && rate <= $0.mMaximum }
    }
}
