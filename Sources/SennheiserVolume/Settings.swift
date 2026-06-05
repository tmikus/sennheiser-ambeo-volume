import Foundation

/// Persisted user settings, backed by UserDefaults.
///
/// `maxVolumeCap` is the central safety value: no command the app issues may
/// exceed it, which is what prevents the wake-from-sleep full-volume blast.
@MainActor
final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard

    private enum Key {
        static let host = "host"
        static let maxVolumeCap = "maxVolumeCap"
        static let coarseStep = "coarseStep"
        static let fineStep = "fineStep"
        static let lastUserVolume = "lastUserVolume"
        static let launchAtLogin = "launchAtLogin"
    }

    private init() {
        defaults.register(defaults: [
            Key.host: "ambeo",
            Key.maxVolumeCap: 40,
            Key.coarseStep: 1,
            Key.fineStep: 1,
            Key.lastUserVolume: 11,
        ])
    }

    /// Hostname or IP of the soundbar (no scheme).
    var host: String {
        get { defaults.string(forKey: Key.host) ?? "ambeo" }
        set { defaults.set(newValue, forKey: Key.host) }
    }

    /// Hard ceiling for any volume the app sends (0...100).
    var maxVolumeCap: Int {
        get { clampPercent(defaults.integer(forKey: Key.maxVolumeCap)) }
        set { defaults.set(clampPercent(newValue), forKey: Key.maxVolumeCap) }
    }

    /// Volume change per key press (default).
    var coarseStep: Int {
        get { max(1, defaults.integer(forKey: Key.coarseStep)) }
        set { defaults.set(max(1, newValue), forKey: Key.coarseStep) }
    }

    /// Volume change per key press with Shift+Option held.
    var fineStep: Int {
        get { max(1, defaults.integer(forKey: Key.fineStep)) }
        set { defaults.set(max(1, newValue), forKey: Key.fineStep) }
    }

    /// Last volume the user intentionally set, restored after wake.
    var lastUserVolume: Int {
        get { clampPercent(defaults.integer(forKey: Key.lastUserVolume)) }
        set { defaults.set(clampPercent(newValue), forKey: Key.lastUserVolume) }
    }
}

/// Clamp an arbitrary integer into the valid 0...100 volume percentage range.
func clampPercent(_ value: Int) -> Int {
    min(100, max(0, value))
}
