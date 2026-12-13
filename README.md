# Philips SpeechMike Premium Air (SMP4000) — macOS Driver, App & CLI

A ground-up native Swift 6 user-space USB HID + CoreAudio HAL driver library (`SMP4000Driver`), macOS SwiftUI Control Center & Menu Bar app (`SpeechMikeAir`), and scriptable CLI (`smp4000ctl`) for the **Philips SMP4000 SpeechMike Premium Air** (`VID 0x0911`, `PID 0x0C1D`) — with compatibility across the Philips SpeechMike HID family (`0x0C1C`, `0x0C1D`, `0x0C1E`, `0x0FA0`).

Works on modern Apple Silicon and Intel macOS (macOS 14+) with **System Integrity Protection (SIP) enabled**, requiring **no kexts, no DriverKit entitlements, and no Input Monitoring TCC permission** for reading hardware buttons, motion sensors, or controlling LEDs.

---

## Features

- **Native User-Space HID Driver (`SMP4000Driver`)**
  - Direct `IOKit.hid` 9-byte bidirectional vendor control protocol (`UsagePage 0xFFA0 / Usage 0x01`) on a dedicated background `CFRunLoop` with hot-plug attach/detach.
  - All 12 SMP4000 push buttons (`Record`, `Play`, `Rewind`, `Fast Forward`, `EoL/Prio`, `Instruction`, `Insert/Overwrite`, `F1`–`F4`, rear `Command` trigger) plus simultaneous chord decoding.
  - Full 10-channel hardware LED matrix (`Record G/R`, `Instruction G/R`, `Ins/Ovr G/R`, `F1`–`F4`) with `Off`, `Slow Blink`, `Fast Blink`, and `Solid On` modes plus automatic dictation/mute state sync.
  - Integrated motion sensor (`0x9E`: Picked Up / Laid Down), wireless status telemetry (`0x94`), hardware serial number (`0x86`), firmware readout (`0x91`), and lossless Event Mode switching (`0x0D` / `0x8D`).
  - Sleep/wake auto-rehandshake (`NSWorkspace.willSleepNotification` / `didWakeNotification`) and reboot-safe shutdown (never writes non-volatile Event Mode during macOS power-off).
  - Software USB topology capture and recovery (`IOKit.usb` `USBDeviceReEnumerate` + dual-companion USB 2.0/3.x `PORT_POWER` cycling).

- **Direct CoreAudio HAL Audio Driver (`SMP4000AudioEngine`)**
  - Lock-free `AudioDeviceCreateIOProcIDWithBlock` streams for both the 44.1 kHz mono USB Microphone and Built-in Speaker.
  - Real-time hardware dB gain readout & range inspection (`+4.0` to `+29.0 dB` mic preamp, `-18.0` to `+12.0 dB` speaker), **Reset to Default (`+11.5 dB` / 30%)** mic button, **Unity Gain (`0.0 dB` / 60%)** speaker button, live dBFS VU meter, temporary default-mic swap/restore, and direct HAL speaker test chime.

- **macOS Control Center, Menu Bar & Dictation Studio (`SpeechMikeAir.app`)**
  - Interactive physical SMP4000 hardware diagram mirroring live button presses and LEDs.
  - Global and per-app auto-switching button remapper with **Smart Record** (quick-tap to toggle recording on/off, hold ≥ 0.35 s for Push-to-Talk), proper `flagsChanged` shortcut dispatch, media keys, clipboard-preserving text macros, shell commands, and app launches.
  - **Dual-Mode Dictation**:
    - **External Dictation App Bridge**: Auto-detects installed **VoiceInk**, **MacWhisper**, **TypeWhisper**, **Superwhisper**, and **Wispr Flow**, with live running/Accessibility/audio-routing diagnostics and automatic Record LED sync.
    - **Built-in Apple Speech**: On-device `SFSpeechRecognizer` fed directly from the SMP4000 CoreAudio HAL endpoint with a non-activating floating HUD overlay and transcript history.
  - **HID Protocol Inspector**: Live 9-byte packet stream, hardware register snapshot (`0x81`–`0x9F`), raw opcode sender, and USB recovery controls.

- **Scriptable CLI (`smp4000ctl`)**
  - Inspect hardware, switch Event Modes, toggle LEDs, manage audio gain/mute/defaults, run USB recovery, watch live decoded HID streams, or send raw 9-byte reports.

---

## Quick Install on Any Mac

Requirements: **macOS 14+** and **Xcode Command Line Tools** (`xcode-select --install`) or Xcode with Swift 6.

```zsh
git clone https://github.com/cuylerstuwe/philips-speechmike-premium-air-smp4000-driver-and-app-osx.git
cd philips-speechmike-premium-air-smp4000-driver-and-app-osx

chmod +x scripts/build-app.sh
./scripts/build-app.sh --install
```

This builds release binaries for `SpeechMikeAir` and `smp4000ctl`, generates the `.icns` app icon, bundles & signs `~/Applications/SpeechMikeAir.app`, links `~/.local/bin/smp4000ctl` (if `~/.local/bin` exists), and installs a login LaunchAgent at `~/Library/LaunchAgents/com.local.SpeechMikeAir.plist`.

Launch the app:

```zsh
open -a "$HOME/Applications/SpeechMikeAir.app"
```

---

## macOS Permissions Guide

| Permission | Needed For | Notes |
| --- | --- | --- |
| **Vendor HID (`0xFFA0`)** | Button presses, LEDs, motion sensor, serial/firmware | Works immediately — **no Input Monitoring TCC required** |
| **Accessibility** | Global shortcuts, triggering external dictation apps (VoiceInk / MacWhisper / etc.), auto-paste | Grant in **System Settings → Privacy & Security → Accessibility** |
| **Microphone** | Live VU level meter & Built-in Apple Speech | Requested automatically on first use |
| **Speech Recognition** | Built-in Apple Speech dictation | Only needed if using the Built-in Apple Speech backend |

### Preserving Permissions Across Future Rebuilds
By default, `scripts/build-app.sh` uses ad-hoc code signing (`-`) when no local signing certificate is found. Because ad-hoc signing changes the binary's code-directory hash on each rebuild, macOS will treat a newly rebuilt app as needing fresh TCC approval.

To keep macOS permissions intact across rebuilds:
1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name it `SpeechMikeAir Local`, set **Identity Type** to *Self Signed Root*, and **Certificate Type** to *Code Signing*.
3. Re-run `./scripts/build-app.sh --install` — it automatically detects and signs with `SpeechMikeAir Local` (or pass `SPEECHMIKE_SIGN_IDENTITY="Your Cert Name"`).

---

## CLI Reference (`smp4000ctl`)

```zsh
smp4000ctl info                     # Model, serial, firmware, USB topology, Event Mode & audio
smp4000ctl info --json              # Machine-readable JSON telemetry
smp4000ctl mode                     # Query current hardware Event Mode (0x8D)
smp4000ctl mode hid                 # Switch to HID Event Mode (0x00)
smp4000ctl mode keyboard            # Switch to Keyboard Mode (0x01)
smp4000ctl led ready                # Apply LED preset (off, ready, record-overwrite, muted, all-on, ...)
smp4000ctl led rec-red slow         # Set individual LED channel (off, slow, fast, on)
smp4000ctl audio status             # Mic & speaker gain (dB & %), mute, and default status
smp4000ctl audio reset-mic          # Reset mic to Philips nominal default (+11.5 dB / 30%, unmuted)
smp4000ctl audio reset-speaker      # Reset speaker to 0.0 dB unity gain (60%)
smp4000ctl audio test-speaker       # Play diagnostic chime directly through SMP4000 speaker
smp4000ctl recover                  # Software USB re-enumeration / hub PORT_POWER recovery
smp4000ctl watch                    # Stream live decoded buttons, motion, wireless & raw hex
smp4000ctl raw 86                   # Send raw 9-byte HID report (Report ID 0)
```

---

## Using `SMP4000Driver` as a Swift Package

Add the repository as a SwiftPM dependency in your `Package.swift` and import `SMP4000Driver`:

```swift
dependencies: [
    .package(
        url: "https://github.com/cuylerstuwe/philips-speechmike-premium-air-smp4000-driver-and-app-osx.git",
        branch: "main"
    )
]
```

## Development & Testing

```zsh
swift test
```

User configuration is stored in `~/Library/Application Support/SpeechMikeAir/config.json`, and diagnostic logs are written to `~/Library/Logs/SpeechMikeAir.log`.

## USB Hub / Docking Station Tip

Some Thunderbolt docks (such as the CalDigit TS4) keep downstream 5 V VBUS energized across Mac reboots for offline charging, which can occasionally leave a bus-powered SMP4000 dock unenumerated after a restart. If you encounter that, either plug the SMP4000 dock's 5 V DC power supply in, connect it directly to a Mac USB port, or place a per-port power-switching (`uhubctl`-compatible) USB hub in front of it so `smp4000ctl recover` can cold-cycle VBUS automatically.

## License

MIT — see [LICENSE](LICENSE).
