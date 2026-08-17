# FnGestures

Hold **fn** and use trackpad gestures to trigger anything. Menubar app, configured entirely from the menu bar.

## Quick start

```bash
./make_app.sh                 # builds dist/FnGestures.app
cp -r dist/FnGestures.app /Applications/
open /Applications/FnGestures.app
```

Grant **Input Monitoring** when prompted (System Settings → Privacy & Security) — required to see key/scroll events. Grant **Accessibility** too if you want scroll-swallowing (fn+scroll not scrolling the page); without it the app still works, it just can't consume events.

## Using it

Click the hand icon in the menu bar:

- **Enabled** — master switch
- **Gestures ▸** — every gesture has a submenu with presets:
  - *Scroll Up/Down*: None, Volume (smooth), Brightness (smooth), Volume Up/Down, Play/Pause, Next/Previous Track, Mute
  - *Swipes / Pinch / Rotate / Taps / Clicks*: None, Volume Up/Down, Play/Pause, Next/Previous, Mute, Brightness Up/Down
  - *Custom Command…* — any shell command (`/bin/zsh -c`)
  - *Sensitivity* — 0.5×–4× per gesture: how much scroll/swipe movement triggers it
- **Swallow Scroll While Holding fn** — stop the page from scrolling while you gesture
- **Natural Scroll Direction** — match System Settings → Trackpad → Scroll direction
- **Invert Swipe Directions** — flip 3/4-finger swipe up/down
- **Launch at Login**, permission shortcuts, **Quit**

Changes apply instantly — no save button, no windows.

Smooth volume: bind *Scroll Up* (or *Scroll Down*) to **Volume (smooth)** and volume follows your fingers continuously with the native volume HUD popup (same for **Brightness (smooth)**). Media keys (play/pause, next, previous) go through the system's Now Playing interface — works with Music, Spotify, browser players, etc.

## Gestures

| Gesture | Trigger |
|---|---|
| Scroll Up/Down/Left/Right | two-finger scroll |
| 3-Finger / 4-Finger Swipe ×4 | swipes |
| Pinch In/Out, Rotate Left/Right | two-finger pinch / twist |
| One/Two/Three-Finger Tap | quick tap (≤0.25s) |
| Click / Right Click | click while fn held |

## Advanced (config file)

`~/.config/fngestures/config.json` — the menu edits this file; you can also hand-edit it, then **Reload Config**. Extra things JSON can do that the menu can't: multiple modifier variants of one gesture (`"modifiers": ["cmd"]`), and more action types:

```jsonc
{ "gesture": "scrollUp", "modifiers": ["cmd"], "action": { "type": "media", "media": "brightnessUp" }, "sensitivity": 1.5 }
```

Action types:

- `{"type": "scrollVolume"}` / `{"type": "scrollBrightness"}` — smooth continuous scroll (bind to scrollUp or scrollDown)
- `{"type": "media", "media": "volumeUp"}` — volumeUp/Down, mute, brightnessUp/Down, playPause, next, previous, launchpad
- `{"type": "key", "key": "p", "mods": ["cmd", "shift"]}` — keys: a-z, 0-9, f1-f20, space, return, tab, escape, delete, forwarddelete, up/down/left/right, home, end, pageup, pagedown, punctuation
- `{"type": "shell", "command": "open -a Terminal"}`
- `{"type": "open", "target": "https://…"}` — add `"kind": "app"` or `"kind": "bundle"` for `open -a` / `open -b`
- `{"type": "mouse", "button": "left"}` — left, right, middle

## Caveats

- **System gestures conflict**: macOS intercepts 3/4-finger swipes (Mission Control, Spaces) and pinch before apps see raw touch data. Disable them in System Settings → Trackpad → More Gestures if they get in the way.
- **Taps**: a tap is also a click — the OS still clicks whatever's under the cursor.
- **Mission Control / Launchpad** can't be triggered by synthetic events on recent macOS; use AppleScript/shell actions if needed.
- **Rebuilding the app invalidates permissions** (ad-hoc signature). If the app stops working after an update, re-grant Input Monitoring/Accessibility, or just delete and re-add it in System Settings.
- If gestures stop responding, open the menu — the status line at the bottom shows tap health; a watchdog re-arms the tap automatically.

## Build

```bash
./build.sh        # just the binary
./make_app.sh     # binary + .app bundle
```

Run with `--debug` to watch event/gesture flow in stdout. Multi-finger gestures use the private `MultitouchSupport.framework` (same one BetterTouchTool uses) — fine for personal use, not App Store.
