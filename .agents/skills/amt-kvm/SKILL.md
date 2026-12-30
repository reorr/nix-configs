---
name: amt-kvm
description: >
  Drive giri's Intel AMT KVM and out-of-band power remotely: capture the screen,
  move/click the mouse, type text, press keys, power-cycle/reset, and recover
  boot-menu generations through the management engine. Use when asked to look
  at giri's screen, boot/BIOS/login screen, click through a GUI, unlock a
  greeter, control a machine with no SSH/display, or recover from a boot loop or
  kernel panic.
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

## Power / reboot via AMT (WS-Man)

AMT answers WS-Man over HTTP Digest at `http://192.168.10.11:16992/wsman` even
when the OS is panicked or hung (as long as wired LAN is connected). Do not use
`amt-kvm key 'ctrl+alt+del'` for reboot on the greeter: it did not reboot the
OS. Use `CIM_PowerManagementService.RequestPowerStateChange`.

Credentials live in `~/.config/amt/giri.env` with optional surrounding quotes;
strip them for shell/curl (never print them):

```sh
U=$(grep '^AMT_USER=' ~/.config/amt/giri.env | cut -d= -f2- | tr -d '\r' | sed "s/^[\"']//; s/[\"']$//")
P=$(grep '^AMT_PASS=' ~/.config/amt/giri.env | cut -d= -f2- | tr -d '\r' | sed "s/^[\"']//; s/[\"']$//")
```

Write SOAP to `/tmp/amt-power.xml` and POST with
`curl -sS -m 15 --digest -u "$U:$P" -H 'Content-Type: application/soap+xml;charset=UTF-8' --data-binary @/tmp/amt-power.xml http://192.168.10.11:16992/wsman`.
Envelope: SOAP 1.2 namespaces `s`, WS-Addressing `a`, WS-Man `w`, CIM `p`;
action `http://schemas.dmtf.org/wbem/wscim/1/cim-schema/2/CIM_PowerManagementService/RequestPowerStateChange`;
ResourceURI `.../CIM_PowerManagementService`; header selector
`Name=Intel(r) AMT Power Management Service`; body:

```xml
<p:RequestPowerStateChange_INPUT>
  <p:PowerState>10</p:PowerState>
  <p:ManagedElement>
    <a:Address>http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</a:Address>
    <a:ReferenceParameters>
      <w:ResourceURI>http://schemas.dmtf.org/wbem/wscim/1/cim-schema/2/CIM_ComputerSystem</w:ResourceURI>
      <w:SelectorSet><w:Selector Name="Name">ManagedSystem</w:Selector></w:SelectorSet>
    </a:ReferenceParameters>
  </p:ManagedElement>
</p:RequestPowerStateChange_INPUT>
```

PowerState: `2` on, `5` soft power-cycle (worked while OS alive), `8` soft off,
`10` reset (use for kernel panic/hang). `ReturnValue=0` means accepted, not
finished; poll SSH (`/proc/uptime`, `systemd-analyze time`) or screenshot with
AMT. Send a fresh `uuid:` MessageID per request.

## Boot menu / recover previous generation

If a new generation boot-loops/panics:

1. AMT reset (`PowerState=10`), then immediately connect KVM and repeatedly send
   Space while the Panasonic logo appears. A persistent KVM session sending
   Space every ~100ms works best (`amt-kvm key space` in a loop also works but
   reconnect latency is ~1-3s per key).
2. Menu stays open (`loader.timeout=0`); screenshot with `amt-kvm shot`.
   Menu lists last 3 NixOS generations plus `Reboot Into Firmware Interface`
   (observed: 126, 125, 124).
3. Press `amt-kvm key down` to move to the previous generation, then
   `amt-kvm key enter` to boot it. Verify via screenshot/SSH uptime.
4. Booting from an open menu adds ~10s to the `loader` phase; not a real
   regression.

## Gotchas

- AMT allows **one KVM viewer**. Close MeshCommander remote desktop before using the tool.
- AMT WS-Man/KVM works during kernel panic and boot hangs; it needs wired LAN/ME
  link up. `ctrl+alt+del` over KVM did not reboot the greeter; use WS-Man power.
- Credentials in `~/.config/amt/giri.env` may be quoted; strip quotes for curl.
  Never print passwords/keys in output or commits.
- Session setup takes ~1-3s; one command per invocation. If you get `socket closed`,
  wait ~1s and retry (previous KVM session may still be releasing).
- KVM must be enabled and user consent off; otherwise screen shows Intel consent screen.
- No clipboard, audio, or file transfer. Only screen + keyboard/mouse.
- `type` sends US layout keysyms; for boot menus/BIOS prefer `key enter`, `key f2`,
  arrow keys (`key down`, `key right`), `key esc`.
- Screenshot is the live framebuffer; if the display is off/suspended, capture fails
  or stays blank — wake with a key/mouse or fix display state first.
