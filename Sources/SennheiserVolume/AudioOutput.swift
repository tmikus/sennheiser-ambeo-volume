import CoreAudio
import Foundation
import Observation

/// Tracks the Mac's current default audio output device and decides whether it
/// is the Ambeo soundbar. The key tap only captures volume keys while the
/// soundbar is the active output; otherwise the keys pass through to macOS.
@MainActor
@Observable
final class AudioOutputMonitor {
    private(set) var isSoundbarActive: Bool = false
    private(set) var outputName: String = "—"

    /// Called whenever `isSoundbarActive` changes.
    @ObservationIgnored var onChange: ((Bool) -> Void)?

    @ObservationIgnored private var listenerBlock: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    func start() {
        refresh()
        installListener()
    }

    func stop() {
        if let block = listenerBlock {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &defaultDeviceAddress,
                DispatchQueue.main,
                block
            )
        }
        listenerBlock = nil
    }

    /// Re-evaluate the current default output device.
    func refresh() {
        let device = Self.defaultOutputDevice()
        let name = device.flatMap { Self.stringProperty($0, kAudioObjectPropertyName) } ?? "Unknown"
        let manufacturer = device.flatMap { Self.stringProperty($0, kAudioObjectPropertyManufacturer) } ?? ""
        let active = Self.looksLikeSoundbar(name: name, manufacturer: manufacturer)

        outputName = name
        if active != isSoundbarActive {
            isSoundbarActive = active
            onChange?(active)
        }
    }

    private func installListener() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // CoreAudio invokes this on the queue we registered (main).
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        listenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultDeviceAddress,
            DispatchQueue.main,
            block
        )
    }

    // MARK: - Matching

    /// The soundbar reports as e.g. name "SB02M", manufacturer "SEN". Match
    /// generously so any Ambeo model / firmware naming still counts.
    private static func looksLikeSoundbar(name: String, manufacturer: String) -> Bool {
        let n = name.uppercased()
        let m = manufacturer.uppercased()
        if m.contains("SENN") || m == "SEN" { return true }
        if n.contains("AMBEO") || n.contains("SB0") { return true }
        return false
    }

    // MARK: - CoreAudio helpers

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID
        )
        guard status == noErr, deviceID != 0 else { return nil }
        return deviceID
    }

    private static func stringProperty(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        // The property returns a +1-retained CFString.
        return value.takeRetainedValue() as String
    }
}
