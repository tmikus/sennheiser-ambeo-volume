import Foundation

/// NX_KEYTYPE_* media-key codes (from IOKit/hidsystem/ev_keymap.h) that arrive
/// inside NSSystemDefined events, plus helpers to unpack the packed `data1`
/// field of such an event.
enum MediaKey: Int {
    case soundUp = 0    // NX_KEYTYPE_SOUND_UP
    case soundDown = 1  // NX_KEYTYPE_SOUND_DOWN
    case mute = 7       // NX_KEYTYPE_MUTE
}

/// Decoded contents of a system-defined media-key event's `data1` word.
struct MediaKeyEvent {
    let key: MediaKey
    let isDown: Bool
    let isRepeat: Bool

    /// Decode from the `data1` value of an NSSystemDefined / subtype-8 event.
    /// Layout: bits 16-31 = key code, bits 8-15 = key state (0x0A down /
    /// 0x0B up), bit 0 = auto-repeat flag.
    init?(data1: Int) {
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        guard let key = MediaKey(rawValue: keyCode) else { return nil }
        let keyFlags = data1 & 0x0000_FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        self.key = key
        self.isDown = (keyState == 0x0A)
        self.isRepeat = (keyFlags & 0x1) == 1
    }
}
