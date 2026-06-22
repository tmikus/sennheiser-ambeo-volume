import AppKit
import ApplicationServices
import CoreGraphics

/// What the tap decided to do with an intercepted key, returned to the
/// controller so it can act (change volume / toggle mute).
enum MediaKeyAction {
    case volumeUp(fine: Bool)
    case volumeDown(fine: Bool)
    case toggleMute
}

/// NSSystemDefined / NX_SYSDEFINED. Not a named CGEventType case, so we match on
/// the raw value.
private let systemDefinedRawValue: UInt32 = 14

/// Installs a HID-level CGEventTap that swallows the hardware volume up/down/
/// mute keys and forwards them as `MediaKeyAction`s. Placement at
/// `.cghidEventTap` is what suppresses the native macOS volume HUD.
@MainActor
final class MediaKeyTap {
    /// Called on the main actor for each handled key. Return is ignored; the
    /// key has already been swallowed by the time this runs.
    var onAction: ((MediaKeyAction) -> Void)?

    /// When false, volume keys are passed straight through to macOS (used when
    /// the soundbar is not the active audio output).
    var captureEnabled: Bool = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var watchdog: Timer?

    // MARK: - Permission

    /// Whether this process currently has Accessibility (TCC) trust, which is
    /// required for an event-swallowing tap.
    var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    /// Prompt the user for Accessibility permission (shows the system dialog
    /// once, then deep-links via the menu if still missing).
    func requestAccessibilityPermission() {
        // Constant value of kAXTrustedCheckOptionPrompt; referenced literally to
        // avoid the non-Sendable global.
        let key = "AXTrustedCheckOptionPrompt"
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: - Lifecycle

    /// Install the tap if permitted. Returns true if the tap is active.
    @discardableResult
    func start() -> Bool {
        guard hasAccessibilityPermission else { return false }
        if eventTap != nil { return true }
        guard installTap() else { return false }
        startWatchdog()
        return true
    }

    func stop() {
        watchdog?.invalidate()
        watchdog = nil
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        runLoopSource = nil
        eventTap = nil
    }

    /// Tear down and reinstall the tap. Used by the watchdog and after wake,
    /// where taps are known to die silently.
    func reinstall() {
        stop()
        _ = start()
    }

    // MARK: - Tap installation

    private func installTap() -> Bool {
        let mask = CGEventMask(1 << systemDefinedRawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<MediaKeyTap>.fromOpaque(userInfo).takeUnretainedValue()
            return tap.handle(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    // MARK: - Callback

    /// The tap callback runs on the run loop thread (main, here). It must never
    /// block — all network work happens elsewhere via `onAction`.
    private nonisolated func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The OS disables taps that time out or on certain input; re-enable.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            MainActor.assumeIsolated {
                if let tap = self.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard type.rawValue == systemDefinedRawValue,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == 8
        else {
            return Unmanaged.passUnretained(event)
        }

        guard let decoded = MediaKeyEvent(data1: nsEvent.data1) else {
            return Unmanaged.passUnretained(event)
        }

        // Only hijack the keys when the soundbar is the active output; otherwise
        // let macOS handle them normally.
        let capture = MainActor.assumeIsolated { self.captureEnabled }
        guard capture else {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        let fine = flags.contains(.maskShift) && flags.contains(.maskAlternate)

        let action: MediaKeyAction?
        switch decoded.key {
        case .soundUp:
            action = decoded.isDown ? .volumeUp(fine: fine) : nil
        case .soundDown:
            action = decoded.isDown ? .volumeDown(fine: fine) : nil
        case .mute:
            // Edge-triggered: toggle on first key-down only, ignore repeats.
            action = (decoded.isDown && !decoded.isRepeat) ? .toggleMute : nil
        }

        guard let action else {
            // A volume key we recognise but with no action (e.g. key-up): still
            // swallow it so the native HUD never appears.
            return nil
        }

        // Hand the action off to the next main-loop tick rather than running it
        // inline. The action drives a SwiftUI HUD render (panel positioning,
        // animation, first-time hosting-view layout) that can occasionally take
        // long enough to blow the event-tap timeout; when it does, the OS fires
        // kCGEventTapDisabledByTimeout, disables the tap, and drops this very
        // keypress — the symptom being a press that shows no HUD until you hit
        // the key again. Returning from the callback immediately keeps the tap
        // healthy and the press registered. Main-queue dispatch also preserves
        // press order for rapid key-repeats.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.onAction?(action)
            }
        }
        // Swallow the event regardless of when the action runs.
        return nil
    }

    // MARK: - Watchdog

    private func startWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let tap = self.eventTap else {
                    self.reinstall()
                    return
                }
                if !CGEvent.tapIsEnabled(tap: tap) {
                    CGEvent.tapEnable(tap: tap, enable: true)
                    // If it still won't enable, rebuild from scratch.
                    if !CGEvent.tapIsEnabled(tap: tap) {
                        self.reinstall()
                    }
                }
            }
        }
    }
}
