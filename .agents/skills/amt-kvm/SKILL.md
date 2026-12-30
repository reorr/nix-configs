---
name: amt-kvm
description: >
  Drive giri's Intel AMT KVM remotely: capture the screen, move/click the mouse,
  type text, and press keys through the out-of-band management engine. Use when
  asked to look at giri's screen, boot/BIOS/login screen, click through a GUI,
  unlock a greeter, or control a machine with no SSH/display.
---

# Intel AMT KVM (giri)

Tool: `amt-kvm` (`~/.local/bin/amt-kvm` -> repo `amt/kvm.js`) or `node amt/kvm.js` from repo root.
Credentials: `~/.config/amt/giri.env` (host/user/AMT password; never print or commit it).
Example config: `amt/giri.env.example`.

## Commands

```sh
amt-kvm shot /tmp/screen.png          # capture KVM framebuffer (PNG), prints WxH
amt-kvm move <x> <y>                  # move pointer
amt-kvm click <x> <y> [left|right|middle]
amt-kvm wheel <x> <y> up|down
amt-kvm type 'some text'              # US keyboard layout; supports \n via key enter
amt-kvm key 'ctrl+alt+del'            # single key or combo
```

Key names: `enter`, `tab`, `esc`, `backspace`, `delete`, `insert`, `home`, `end`,
`pageup`, `pagedown`, `left`, `up`, `right`, `down`, `space`, `f1`..`f12`,
`capslock`, `numlock`, `scrolllock`, `printscreen`, `pause`, plus `ctrl`, `shift`,
`alt`, `meta`/`win` modifiers.

## Workflow

1. `amt-kvm shot /tmp/s.png` and inspect the PNG (use the image reader) before acting.
2. Translate coordinates from the shown PNG to pixels: giri is **2160x1440**.
3. Act, then take another shot to verify.
4. For a password field: click its center first, then `amt-kvm type '<pw>'`, then
   `amt-kvm key enter`.

Current giri greeter: password field center around `(1080, 794)`.

## Login from Airlock greeter

Airlock hides the login card behind a wallpaper/clock after idle. Flow:

1. `amt-kvm shot /tmp/s.png` — if only wallpaper/clock is visible, reveal the card with
   `amt-kvm key shift` (Shift alone types nothing).
2. Read desktop login password from `~/.config/amt/giri.env` (`GIRI_PASS`). Never print
   or commit it. If missing, ask the user.
3. `amt-kvm type "$GIRI_PASS"` then `amt-kvm key enter`, wait ~2s, screenshot.
4. Success: Niri desktop (first login shows "Important Hotkeys" overlay; close with
   `amt-kvm key esc`).
5. Wrong password shows `Incorrect password. Please try again.` and clears the field;
   retry once, don't spam.

`type`/`key` auto-send a harmless Shift warmup first: AMT KVM swallows the first key
of a fresh session, and 200ms pacing avoids dropped keys. Do not add a dummy char.

Logout via SSH (returns to greeter):

```sh
loginctl list-sessions --no-legend | awk '$3=="imo" && $4=="seat0" {print $1}'
sudo loginctl terminate-session <id>
```

## Gotchas

- AMT allows **one KVM viewer**. Close MeshCommander remote desktop before using the tool.
- Session setup takes ~1-3s; one command per invocation. If you get `socket closed`,
  wait ~1s and retry (previous KVM session may still be releasing).
- KVM must be enabled and user consent off; otherwise screen shows Intel consent screen.
- No clipboard, audio, or file transfer. Only screen + keyboard/mouse.
- `type` sends US layout keysyms; for boot menus/BIOS prefer `key enter`, `key f2`,
  arrow keys (`key down`, `key right`), `key esc`.
- Screenshot is the live framebuffer; if the display is off/suspended, capture fails
  or stays blank — wake with a key/mouse or fix display state first.
