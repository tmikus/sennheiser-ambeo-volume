# Ambeo Volume

A tiny macOS menu-bar app that hijacks the hardware **volume up / down / mute**
keys and uses them to control a **Sennheiser Ambeo Soundbar** over its local
HTTP API — so the keys behave like normal volume controls even though the bar is
connected over HDMI (where macOS can't change its volume natively).

It also fixes the **wake-from-sleep full-volume blast**: every command is
clamped to a configurable cap, and after the Mac wakes the app restores your last
volume and re-checks several times to catch the delayed HDMI reset.

And it works around the **silent-after-wake HDMI audio** bug in macOS 27: after
wake or a re-plug the Mac plays into the soundbar but nothing comes out (and
some players stall). Changing the device's sample rate restarts the HDMI audio
stream, so whenever the soundbar (re)appears, on wake, and at launch, the app
switches it to another rate and back once the HDMI link has settled. The ↻
button next to the output name in the menu does the same on demand.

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
make app          # builds, bundles, signs SennheiserVolume.app
make install      # copies it to /Applications (stable path)
```

### Signing identity (so Accessibility is remembered)

macOS keys the **Accessibility** permission to the code-signing identity, so a
stable identity means you only grant it once. `make` signs with a self-signed
certificate named **`Ambeo Volume Local`** by default. Create it once:

1. Keychain Access → menu **Certificate Assistant → Create a Certificate…**
2. Name `Ambeo Volume Local`, Identity Type *Self Signed Root*, Certificate
   Type *Code Signing* (tick "Let me override defaults" to set a long validity).
3. The first `make app` will ask to use the key — click **Always Allow**.

Override or disable signing if needed:

```sh
make app SIGN_ID="My Other Identity"   # use a different cert
make app SIGN_ID=                      # ad-hoc (re-grant after most rebuilds)
```

After switching identities once, clear any stale grant and re-approve:

```sh
tccutil reset Accessibility uk.mikus.SennheiserVolume
```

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
