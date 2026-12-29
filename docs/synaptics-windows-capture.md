# Reverse-engineering the Synaptics 06cb:00c6 fingerprint reader (Windows side)

This is a self-contained prompt. Paste it into any AI assistant **running on Windows** on the
Panasonic CF-FV1 laptop, or use it as a step-by-step guide.

## Goal

The Linux `fprintd` finger reader doesn't work on this laptop because the Synaptics
`06cb:00c6` sensor (firmware 10.1, security level 0xa10f) **ignores all plaintext BMKT
commands** after `GET_VERSION`, returning a bare `01 04` to every command (FPS_INIT,
QUERY_PAIRING, DISABLE_PAIRING, etc.), and its interrupt endpoint (0x83) is silent.

The hypothesis is that **Windows talks to the sensor over a paired/encrypted secure channel**
(the exact behavior documented upstream for the Synaptics FS7606/FS7605 family; see
libfprint issue #943). Linux's libfprint only speaks plaintext BMKT and has no crypto code,
so we need to learn what Windows does differently.

The Windows capture will tell us one of three things:
1. There is a plaintext **pairing/unpair handshake** we can reproduce (easiest fix).
2. There is a **secure-channel handshake** with a recoverable key (hard but doable).
3. Pairing is **locked to OEM/Microsoft keys** (the "not supportable" wall).

## What I need you to capture (do this first, before any analysis)

A **USBPcap** capture of the Windows fingerprint driver during real activity.

### Steps

1. Download and install **Wireshark** from https://www.wireshark.org/ — during install, make
   sure the **USBPcap** component is selected (it's selected by default).
2. Identify the fingerprint reader's USB bus/device in Device Manager (it appears under
   "Biometric devices" as a Synaptics reader).
3. Open Wireshark, find the USBPcap interface that matches the reader. If unsure, capture on
   **all** USBPcap interfaces — we can filter later.
4. Start capture.
5. **Provoke the exact traffic we care about**, in this order:
   - Trigger a Windows Hello fingerprint **enroll** (add a fingerprint in Settings →
     Accounts → Sign-in options → Windows Hello Fingerprint). Capture the whole enrollment.
   - Trigger a **verification/authentication** (lock the screen, then unlock with the
     fingerprint).
   - If possible, also trigger a "remove fingerprint" operation.
6. Stop capture and save the .pcapng file.
7. Also capture a **boot-time / service-restart** event if you can: restart the "Windows
   Biometric Service" (`net stop WbioSrvc && net start WbioSrvc` in an admin terminal) *while
   capturing*, then immediately do one verify. This is important because prior analysis
   showed the secure session **survives a restart** — the handshake happens elsewhere.

## What to report back

Once you have the capture, answer these specific questions (do NOT skip any):

### 1. Is the bulk traffic encrypted?
Filter the capture to the fingerprint device's bulk endpoints (`usb.transfer_type == 2` or
by device address). Look at the first byte of each bulk IN/OUT payload:
- If payloads start with `17 03 03` (TLS application data) → **encrypted channel confirmed**.
- If they start with `16` → there's a visible **TLS handshake** (gold — capture it fully).
- If they contain `FE` followed by a small msg id (like `11`, `51`, `61`, `65`, `81`) →
  **plaintext BMKT** (this would change everything — report it immediately).

### 2. Is there ANY plaintext control-transfer command?
Look for control transfers (`bmRequestType` field) during the *very start* of capture, around
driver load / first use. Specifically note:
- Any `bmRequestType 0xC0` / `bRequest 0x14` reads (prior work saw one return `01 00`).
- Any other vendor control reads/writes that look like a key/pairing/channel query.

### 3. What does the handshake look like at first use?
If you can capture from a cold boot (or after `net stop WbioSrvc`, unplug/replug is not
possible on this laptop, so use service restart + full reboot), find the **first** bulk
exchange after the driver loads. Report the first ~5 OUT and ~5 IN bulk payloads as hex.

### 4. What are the payload sizes?
List the distinct OUT/IN bulk payload **lengths** (in bytes) you see during enroll and verify.
Prior analysis of a working plaintext sensor showed enrollment is dominated by a repeated
`OUT 66 → IN 95` cycle (~36-byte and ~64-byte payloads after ~21 bytes of TLS overhead).
The lengths alone help us map which BMKT commands are being tunneled.

### 5. Interrupt endpoint behavior
Filter to the interrupt endpoint (0x83). Report:
- The frame size (prior work saw 7-byte plaintext frames `01|02 00 00 00 00 00 01 XX`).
- Whether these frames are plaintext even when bulk is encrypted.

## After you have all that

Present the answers, and I'll use them to decide the implementation path:
- Plaintext pairing handshake found → small libfprint patch.
- Recoverable secure channel → implement the channel in the libfprint `synaptics` driver.
- Locked pairing → document as unsupported, look into fwupd firmware update instead.

## Context I already know (so you don't have to re-derive it)

- Device: Synaptics `06cb:00c6`, Prometheus touch sensor, firmware 10.1, product 0x41,
  security level 0xa10f, serial `d25a22221178`.
- libfprint's `synaptics` driver speaks **plaintext BMKT only**: command = `1-byte FW header
  (0xA7 ACE) + FE + seq + msg_id + payload_len + payload` (note: driver omits CRC32 in its
  `bmkt_compose_message`; the BMKT spec calls for a trailing CRC32).
- Response = `2-byte FW header + FE + seq + msg_id + payload_len + payload + CRC32`.
- The sensor answers `GET_VERSION` (0x01) correctly, but then returns `01 04` to everything.
- `0x04` is `USB_ASYNC_MESSAGE_PENDING` in the driver's own header (synaptics.h).
- Upstream issue #943 (Synaptics FS7606 06cb:00e9) established that Windows wraps *all* bulk
  traffic in TLS-shaped records while the interrupt endpoint stays plaintext, and that some
  FS7606 units *do* accept plaintext anyway — ours does not.

## Success criteria

The single most valuable deliverable is: **the hex dump of the first bulk exchange after a
cold boot or service restart** (the handshake), plus a **yes/no on whether bulk traffic is
TLS-wrapped**. That alone will let me tell you if this is feasible without a
multi-week crypto reverse-engineering effort.
