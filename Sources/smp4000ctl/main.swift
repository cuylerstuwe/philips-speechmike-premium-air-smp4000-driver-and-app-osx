import Foundation
import SMP4000Driver

@main
struct SMP4000CLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            printUsage()
            exit(0)
        }

        switch command {
        case "-h", "--help", "help":
            printUsage()
        case "info":
            let asJSON = args.contains("--json")
            await runInfo(asJSON: asJSON)
        case "mode":
            await runMode(Array(args.dropFirst()))
        case "led":
            await runLED(Array(args.dropFirst()))
        case "watch":
            let keepMode = args.contains("--keep-mode")
            await runWatch(keepMode: keepMode)
        case "audio":
            await runAudio(Array(args.dropFirst()))
        case "recover":
            await runRecover()
        case "raw":
            await runRaw(Array(args.dropFirst()))
        default:
            fputs("Unknown command: \(command)\n\n", stderr)
            printUsage()
            exit(1)
        }
    }

    static func printUsage() {
        print("""
        smp4000ctl — Philips SMP4000 SpeechMike Premium Air CLI Driver

        USAGE:
          smp4000ctl info [--json]
              Inspect connected SMP4000 identity, serial, firmware, event mode, and audio endpoints.

          smp4000ctl mode [hid|keyboard|browser|windows-sr|dragon-mac|dragon-win]
              Get or set the hardware Event Mode (0x8D / 0x0D).

          smp4000ctl led <preset>
              Apply an LED preset: off, ready, record-overwrite, record-insert,
              standby-overwrite, standby-insert, muted, all-on.

          smp4000ctl led <channel> <off|slow|fast|on>
              Control an individual LED channel: rec-green, rec-red, instr-green, instr-red,
              ins-green, ins-red, f1, f2, f3, f4.

          smp4000ctl watch [--keep-mode]
              Stream live decoded button presses, motion events, wireless status, and raw hex reports.
              Switches to HID mode during watch and restores previous mode on Ctrl-C unless --keep-mode.

          smp4000ctl audio status
          smp4000ctl audio mic-volume <0-100>
          smp4000ctl audio mic-mute <on|off>
          smp4000ctl audio reset-mic
          smp4000ctl audio speaker-volume <0-100>
          smp4000ctl audio speaker-mute <on|off>
          smp4000ctl audio reset-speaker
          smp4000ctl audio set-default-input
          smp4000ctl audio test-speaker

          smp4000ctl recover
              Attempt software USB recovery (re-enumeration and dual-companion hub PORT_POWER cycle)
              using the live or cached SMP4000 USB hub/port topology.

          smp4000ctl raw <hex-bytes...>
              Send up to 9 hex bytes (e.g. `smp4000ctl raw 86` or `smp4000ctl raw 02 00 00 00 00 00 03 00 00`)
              and print any incoming replies.
        """)
    }

    static func connectTransport() throws -> SMP4000HIDTransport {
        let transport = SMP4000HIDTransport()
        try transport.start()
        guard transport.isConnected else {
            transport.stop()
            fputs("Error: No Philips SpeechMike (VID 0x0911, UsagePage 0xFFA0) found.\n", stderr)
            exit(2)
        }
        return transport
    }

    static func runInfo(asJSON: Bool) async {
        do {
            let transport = try connectTransport()
            defer { transport.stop() }
            let desc = transport.currentDescriptor!

            var isPremium = false
            if let r = try? await transport.sendCommandAndWait(.isSpeechMikePremium, timeout: 1.0),
               case let .premiumCheck(p, _) = SMP4000Protocol.decodeInputReport(r) {
                isPremium = p
            }

            var deviceCode: UInt16 = 0
            if isPremium,
               let r = try? await transport.sendCommandAndWait(.getDeviceCodeSMP, timeout: 1.0),
               case let .deviceCodeSMP(_, a, t, p) = SMP4000Protocol.decodeInputReport(r) {
                deviceCode = max(a, max(t, p))
            }

            var serial: String?
            if let r = try? await transport.sendCommandAndWait(.getSerialNumber, timeout: 1.0),
               case let .serialNumber(s) = SMP4000Protocol.decodeInputReport(r) {
                serial = s
            }

            var firmware: SMP4000FirmwareInfo?
            if let r = try? await transport.sendCommandAndWait(.getFirmwareVersion, timeout: 1.0),
               case let .firmware(fw) = SMP4000Protocol.decodeInputReport(r) {
                firmware = fw
            }

            var eventMode: SMP4000EventMode = .keyboard
            if let r = try? await transport.sendCommandAndWait(.getEventMode, timeout: 1.0),
               case let .eventMode(m) = SMP4000Protocol.decodeInputReport(r) {
                eventMode = m
            }

            var sensorHex: String?
            if let r = try? await transport.sendCommandAndWait(.getSensorTelemetry, timeout: 0.5),
               case let .sensorTelemetry(hex) = SMP4000Protocol.decodeInputReport(r) {
                sensorHex = hex
            }

            let model = SMP4000DeviceModel(rawValue: deviceCode) ?? .unknown
            let audioState = await MainActor.run { () -> SMP4000AudioState in
                let engine = SMP4000AudioEngine()
                let s = engine.state
                engine.shutdown()
                return s
            }

            if asJSON {
                let payload: [String: Any] = [
                    "vendorID": String(format: "0x%04X", desc.vendorID),
                    "productID": String(format: "0x%04X", desc.productID),
                    "usbProduct": desc.productName,
                    "model": model.displayName,
                    "deviceCode": Int(deviceCode),
                    "serialNumber": serial ?? "",
                    "firmware": firmware?.summary ?? "Unknown",
                    "sensorTelemetry9F": sensorHex ?? "",
                    "eventMode": eventMode.cliName,
                    "eventModeRaw": Int(eventMode.rawValue),
                    "audioInput": audioState.inputEndpoint?.name ?? "",
                    "audioInputVolume": audioState.inputVolume,
                    "audioInputMuted": audioState.inputMuted,
                    "audioOutput": audioState.outputEndpoint?.name ?? "",
                    "audioOutputVolume": audioState.outputVolume,
                    "audioOutputMuted": audioState.outputMuted,
                ]
                let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
                print(String(data: data, encoding: .utf8) ?? "{}")
            } else {
                print("Device:        \(model.displayName)")
                print("USB IDs:       VID \(String(format: "0x%04X", desc.vendorID))  PID \(String(format: "0x%04X", desc.productID))  (\(desc.productName))")
                print("Device Code:   \(deviceCode)")
                print("Serial Number: \(serial ?? "Unavailable")")
                print("Firmware:      \(firmware?.summary ?? "Unknown")")
            if let rfHex = sensorHex { print("Sensor (0x9F): \(rfHex)") }
                if let topo = SMP4000USBRecovery.detectCurrentTopology(deviceLocationID: UInt32(truncatingIfNeeded: desc.locationID)) {
                    print("USB Topology:  \(topo.parentHubName) (\(topo.hubLocationHex)) Port \(topo.portNumber) [PPPS=\(topo.supportsPerPortPower ? "YES" : "NO")]")
                }
                print("Event Mode:    \(eventMode.displayName) (\(eventMode.rawValue) / \(eventMode.cliName))")
                if let mic = audioState.inputEndpoint {
                    print(String(format: "Mic Audio:     %@ (%.0f Hz, %dch, vol %.0f%%, %@%@)",
                                 mic.name, mic.sampleRate, mic.channels, audioState.inputVolume * 100,
                                 audioState.inputMuted ? "MUTED" : "Active",
                                 audioState.isDefaultInput ? ", DEFAULT" : ""))
                }
                if let spk = audioState.outputEndpoint {
                    print(String(format: "Speaker Audio: %@ (%.0f Hz, %dch, vol %.0f%%, %@%@)",
                                 spk.name, spk.sampleRate, spk.channels, audioState.outputVolume * 100,
                                 audioState.outputMuted ? "MUTED" : "Active",
                                 audioState.isDefaultOutput ? ", DEFAULT" : ""))
                }
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runMode(_ args: [String]) async {
        do {
            let transport = try connectTransport()
            defer { transport.stop() }

            if let requested = args.first {
                guard let mode = SMP4000EventMode.fromCLI(requested) else {
                    fputs("Invalid event mode '\(requested)'. Expected: hid, keyboard, browser, windows-sr, dragon-mac, dragon-win\n", stderr)
                    exit(1)
                }
                try transport.sendReport(SMP4000Protocol.encodeSetEventMode(mode))
                try? await Task.sleep(nanoseconds: 100_000_000)
            }

            let reply = try await transport.sendCommandAndWait(.getEventMode, timeout: 1.5)
            if case let .eventMode(current) = SMP4000Protocol.decodeInputReport(reply) {
                print("Event Mode: \(current.displayName) (\(current.cliName), raw=\(current.rawValue))")
            } else {
                print("Raw 0x8D reply: \(reply.map { String(format: "%02X", $0) }.joined(separator: " "))")
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runLED(_ args: [String]) async {
        guard let target = args.first?.lowercased() else {
            fputs("Usage: smp4000ctl led <preset|channel> [off|slow|fast|on]\n", stderr)
            exit(1)
        }

        do {
            let transport = try connectTransport()
            defer { transport.stop() }

            let presetMap: [String: SMP4000LEDPreset] = [
                "off": .off,
                "ready": .ready,
                "record-overwrite": .recordOverwrite,
                "record-insert": .recordInsert,
                "standby-overwrite": .standbyOverwrite,
                "standby-insert": .standbyInsert,
                "muted": .muted,
                "all-on": .allOn,
            ]

            if let preset = presetMap[target] {
                try transport.sendReport(preset.state.encodeReport())
                print("Applied LED preset: \(preset.displayName)")
                return
            }

            guard let channel = SMP4000LED.fromCLI(target),
                  let modeArg = args.dropFirst().first,
                  let mode = SMP4000LEDMode.fromCLI(modeArg) else {
                fputs("Invalid LED preset or channel/mode.\n", stderr)
                exit(1)
            }

            var state = SMP4000LEDState()
            state[channel] = mode
            try transport.sendReport(state.encodeReport())
            print("Set \(channel.displayName) -> \(mode.displayName)")
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runWatch(keepMode: Bool) async {
        final class WatchDelegate: SMP4000HIDTransportDelegate, @unchecked Sendable {
            let formatter: DateFormatter = {
                let f = DateFormatter()
                f.dateFormat = "HH:mm:ss.SSS"
                return f
            }()
            func hidTransport(_ transport: SMP4000HIDTransport, didAttach descriptor: SMP4000HIDDeviceDescriptor) {
                print("[\(formatter.string(from: Date()))] ATTACHED \(descriptor.productName)")
            }
            func hidTransportDidDetach(_ transport: SMP4000HIDTransport) {
                print("[\(formatter.string(from: Date()))] DETACHED")
            }
            func hidTransport(_ transport: SMP4000HIDTransport, didReceiveReport bytes: [UInt8]) {
                let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
                let desc = SMP4000Protocol.describeReport(bytes, direction: .incoming)
                print("[\(formatter.string(from: Date()))] <- \(hex)  | \(desc)")
                fflush(stdout)
            }
            func hidTransport(_ transport: SMP4000HIDTransport, didSendReport bytes: [UInt8]) {}
        }

        do {
            let transport = try connectTransport()
            let delegate = WatchDelegate()
            transport.delegate = delegate

            var originalMode: SMP4000EventMode?
            if !keepMode {
                if let r = try? await transport.sendCommandAndWait(.getEventMode, timeout: 1.0),
                   case let .eventMode(m) = SMP4000Protocol.decodeInputReport(r) {
                    originalMode = m
                    if m != .hid {
                        try transport.sendReport(SMP4000Protocol.encodeSetEventMode(.hid))
                        print("Switched hardware to HID Event Mode (will restore \(m.displayName) on Ctrl-C)...")
                    }
                }
            }

            print("Watching SMP4000 HID events — press buttons or move device. Press Ctrl-C to stop.")
            fflush(stdout)

            signal(SIGINT, SIG_IGN)
            let sigSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                sigSource.setEventHandler {
                    sigSource.cancel()
                    continuation.resume()
                }
                sigSource.resume()
            }

            if !keepMode, let originalMode, originalMode != .hid {
                try? transport.sendReport(SMP4000Protocol.encodeSetEventMode(originalMode))
                print("\nRestored \(originalMode.displayName).")
            }
            transport.stop()
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func runAudio(_ args: [String]) async {
        let sub = args.first ?? "status"
        await MainActor.run {
            let engine = SMP4000AudioEngine()
            defer { engine.shutdown() }

            switch sub {
            case "status":
                let s = engine.state
                if let mic = s.inputEndpoint {
                    print(String(format: "Mic:     %@ | Gain: %.0f%% (%+.1f dB; range %+.1f..%+.1f dB) | Mute: %@ | Default: %@",
                                 mic.name, s.inputVolume * 100, s.inputVolumeDB, s.inputMinDB, s.inputMaxDB, s.inputMuted ? "YES" : "NO", s.isDefaultInput ? "YES" : "NO"))
                } else {
                    print("Mic:     Not found")
                }
                if let spk = s.outputEndpoint {
                    print(String(format: "Speaker: %@ | Vol:  %.0f%% (%+.1f dB; range %+.1f..%+.1f dB) | Mute: %@ | Default: %@",
                                 spk.name, s.outputVolume * 100, s.outputVolumeDB, s.outputMinDB, s.outputMaxDB, s.outputMuted ? "YES" : "NO", s.isDefaultOutput ? "YES" : "NO"))
                } else {
                    print("Speaker: Not found")
                }

            case "reset-mic":
                _ = engine.resetInputGainToDefault()
                print(String(format: "Reset mic gain to default: %.0f%% (%+.1f dB), unmuted.",
                             engine.state.inputVolume * 100, engine.state.inputVolumeDB))

            case "reset-speaker":
                _ = engine.resetOutputVolumeToUnity()
                print(String(format: "Reset speaker to unity gain: %.0f%% (%+.1f dB).",
                             engine.state.outputVolume * 100, engine.state.outputVolumeDB))

            case "mic-volume":
                guard let pct = args.dropFirst().first.flatMap(Float.init) else {
                    fputs("Usage: smp4000ctl audio mic-volume <0-100>\n", stderr)
                    exit(1)
                }
                _ = engine.setInputVolume(pct / 100.0)
                print("Set mic volume to \(Int(pct))%")

            case "mic-mute":
                let val = args.dropFirst().first?.lowercased()
                guard val == "on" || val == "off" else {
                    fputs("Usage: smp4000ctl audio mic-mute <on|off>\n", stderr)
                    exit(1)
                }
                _ = engine.setInputMuted(val == "on")
                print("Set mic mute = \(val!)")

            case "speaker-volume":
                guard let pct = args.dropFirst().first.flatMap(Float.init) else {
                    fputs("Usage: smp4000ctl audio speaker-volume <0-100>\n", stderr)
                    exit(1)
                }
                _ = engine.setOutputVolume(pct / 100.0)
                print("Set speaker volume to \(Int(pct))%")

            case "speaker-mute":
                let val = args.dropFirst().first?.lowercased()
                guard val == "on" || val == "off" else {
                    fputs("Usage: smp4000ctl audio speaker-mute <on|off>\n", stderr)
                    exit(1)
                }
                _ = engine.setOutputMuted(val == "on")
                print("Set speaker mute = \(val!)")

            case "set-default-input":
                let ok = engine.setSpeechMikeAsDefaultInput()
                print(ok ? "SpeechMike is now default macOS input." : "Failed to set default input.")

            case "test-speaker":
                engine.playSpeakerTestChime()
                print("Playing diagnostic chime to SpeechMike speaker...")
                RunLoop.current.run(until: Date().addingTimeInterval(0.95))

            default:
                fputs("Unknown audio subcommand: \(sub)\n", stderr)
                exit(1)
            }
        }
    }

    static func runRecover() async {
        let cached = ConfigurationStore.load().lastUSBTopology
        print("Running software USB recovery for Philips SMP4000...")
        let result = await SMP4000USBRecovery.attemptRecovery(lastTopology: cached)
        for step in result.steps {
            print("  • \(step)")
        }
        if result.succeeded {
            print("Recovery succeeded — SMP4000 is visible on USB.")
        } else {
            if let rec = result.recommendation {
                print("Recommendation: \(rec)")
            }
            exit(2)
        }
    }

    static func runRaw(_ args: [String]) async {
        guard !args.isEmpty else {
            fputs("Usage: smp4000ctl raw <hex-bytes...>\n", stderr)
            exit(1)
        }
        var bytes: [UInt8] = []
        for token in args {
            let cleaned = token.hasPrefix("0x") || token.hasPrefix("0X") ? String(token.dropFirst(2)) : token
            guard let b = UInt8(cleaned, radix: 16) else {
                fputs("Invalid hex byte: '\(token)'\n", stderr)
                exit(1)
            }
            bytes.append(b)
        }
        guard bytes.count <= 9 else {
            fputs("Error: Philips HID reports are at most 9 bytes.\n", stderr)
            exit(1)
        }

        final class RawDelegate: SMP4000HIDTransportDelegate, @unchecked Sendable {
            func hidTransport(_ transport: SMP4000HIDTransport, didAttach descriptor: SMP4000HIDDeviceDescriptor) {}
            func hidTransportDidDetach(_ transport: SMP4000HIDTransport) {}
            func hidTransport(_ transport: SMP4000HIDTransport, didSendReport bytes: [UInt8]) {
                print("-> OUT: \(bytes.map { String(format: "%02X", $0) }.joined(separator: " "))")
            }
            func hidTransport(_ transport: SMP4000HIDTransport, didReceiveReport bytes: [UInt8]) {
                let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
                print("<- IN:  \(hex)  | \(SMP4000Protocol.describeReport(bytes, direction: .incoming))")
            }
        }

        do {
            let transport = try connectTransport()
            let del = RawDelegate()
            transport.delegate = del
            defer { transport.stop() }
            try transport.sendReport(bytes)
            try? await Task.sleep(nanoseconds: 400_000_000)
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
