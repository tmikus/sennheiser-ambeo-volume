# Ambeo Volume

A tiny macOS menu-bar app that hijacks the hardware **volume up / down / mute**
keys and uses them to control a **Sennheiser Ambeo Soundbar** over its local
HTTP API — so the keys behave like normal volume controls even though the bar is
connected over HDMI (where macOS can't change its volume natively).

It also fixes the **wake-from-sleep full-volume blast**: every command is
clamped to a configurable cap, and after the Mac wakes the app restores your last
volume and re-checks several times to catch the delayed HDMI reset.

## How it works

- A HID-level `CGEventTap` captures and **swallows** the three volume keys (so
  the native macOS volume HUD never appears) and translates them into volume
  changes sent to `http://ambeo`.
- The keys are only hijacked while the **soundbar is the active audio output**
  (detected via CoreAudio, updated live). On headphones / the monitor / any
  other output, the volume keys pass straight through to macOS as normal. The
  menu shows the current output and whether keys are being controlled.
- Network sends are coalesced (latest-wins), so holding a key ramps smoothly but
  only fires a handful of HTTP requests.
- A custom floating overlay replaces the suppressed native volume HUD.
- `Shift+Option` + volume key = fine 1-step adjustment.

The soundbar API (plain HTTP GET, no auth):
- `GET /api/getData?path=player:volume&roles=value` → `[{"type":"i32_","i32_":N}]`
- `GET /api/setData?path=player:volume&roles=value&value={"type":"i32_","i32_":N}`
- mute via `path=settings:/mediaPlayer/mute`, value `{"type":"bool_","bool_":…}`

## Build

```sh
make app          # builds, bundles, ad-hoc signs SennheiserVolume.app
make install      # copies it to /Applications (stable path)
```

### Recommended: stable signing identity

macOS keys the **Accessibility** permission to the code-signing identity. With
ad-hoc signing you must re-approve Accessibility after most rebuilds. Create a
self-signed code-signing certificate once (Keychain Access → Certificate
Assistant → *Create a Certificate…* → name e.g. `Ambeo Volume Local`, type
*Code Signing*), then:

```sh
make app SIGN_ID="Ambeo Volume Local"
```

Now the Accessibility grant survives rebuilds.

## First run

1. `make install` then launch **Ambeo Volume** from /Applications.
2. The app requests **Accessibility** permission (System Settings → Privacy &
   Security → Accessibility). Enable it for Ambeo Volume — this is required to
   capture the volume keys. The app installs the key tap automatically once
   granted (no relaunch needed).
3. Use the menu-bar icon to set the **max volume cap**, the **soundbar host**
   (default `ambeo`), and **Launch at login**.

## Notes

- Default max-volume cap is **40** — adjust in the menu.
- If the soundbar's hostname isn't `ambeo`, set it (or its IP) in the menu.
- If `setData` ever fails with a permission error, enable "3rd Party Access" on
  the bar (Sennheiser Sound Control Protocol). Not required in testing.
