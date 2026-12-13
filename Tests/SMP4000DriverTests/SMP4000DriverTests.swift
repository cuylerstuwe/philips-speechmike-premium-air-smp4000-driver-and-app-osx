import Foundation
import Testing
@testable import SMP4000Driver

@Suite("SMP4000 HID Protocol & Configuration Tests")
struct SMP4000DriverTests {

    @Test("Decodes all 12 SMP4000 physical buttons from 0x80 input reports")
    func decodeSingleButtons() {
        let cases: [([UInt8], SMP4000Button)] = [
            ([0x80, 0, 0, 0, 0, 0, 0, 0x02, 0x00], .f1),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x04, 0x00], .f2),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x08, 0x00], .f3),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x10, 0x00], .f4),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x20, 0x00], .command),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x00, 0x01], .record),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x00, 0x04], .play),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x00, 0x08], .fastForward),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x00, 0x10], .rewind),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x00, 0x20], .eolPrio),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x00, 0x40], .insertOverwrite),
            ([0x80, 0, 0, 0, 0, 0, 0, 0x00, 0x80], .instruction),
        ]

        for (raw, expected) in cases {
            let decoded = SMP4000Protocol.decodeInputReport(raw)
            #expect(decoded == .buttons(bitmask: expected.bitMask, pressed: [expected]))
        }
    }

    @Test("Decodes simultaneous multi-button chords and release")
    func decodeButtonChords() {
        let chord: [UInt8] = [0x80, 0, 0, 0, 0, 0, 0, 0x22, 0x05] // F1 + Command + Record + Play
        if case let .buttons(_, pressed) = SMP4000Protocol.decodeInputReport(chord) {
            #expect(pressed == [.f1, .command, .record, .play])
        } else {
            Issue.record("Expected button report")
        }

        let released: [UInt8] = [0x80, 0, 0, 0, 0, 0, 0, 0, 0]
        #expect(SMP4000Protocol.decodeInputReport(released) == .buttons(bitmask: 0, pressed: []))
    }

    @Test("Encodes 10-channel LED matrix matching Philips SpeechMike HID specification")
    func encodeLEDMatrix() {
        var s = SMP4000LEDState()
        #expect(s.encodeReport() == [0x02, 0, 0, 0, 0, 0, 0, 0, 0])

        s[.recordGreen] = .on
        #expect(s.encodeReport() == [0x02, 0, 0, 0, 0, 0, 0x03, 0, 0])

        s = SMP4000LEDState()
        s[.recordRed] = .blinkSlow
        #expect(s.encodeReport() == [0x02, 0, 0, 0, 0, 0, 0x04, 0, 0])

        s = SMP4000LEDState()
        s[.instructionRed] = .on
        #expect(s.encodeReport() == [0x02, 0, 0, 0, 0, 0, 0xC0, 0, 0])

        s = SMP4000LEDState()
        s[.insertOverwriteGreen] = .on
        #expect(s.encodeReport() == [0x02, 0, 0, 0, 0, 0, 0, 0x30, 0])

        s = SMP4000LEDState()
        s[.f1] = .on
        s[.f2] = .blinkFast
        s[.f3] = .blinkSlow
        s[.f4] = .on
        // F1=11<<6 (0xC0) | F2=10<<4 (0x20) | F3=01<<2 (0x04) | F4=11<<0 (0x03) = 0xE7
        #expect(s.encodeReport() == [0x02, 0, 0, 0, 0, 0, 0, 0, 0xE7])
    }

    @Test("Decodes Philips SMP4000 handshake responses")
    func decodeHardwareHandshakeFixtures() {
        // Synthetic Philips SMP4000 handshake fixtures matching protocol layout
        let isPrem = SMP4000Protocol.decodeInputReport([0x83, 0x00, 0x00, 0x00, 0x01, 0x00, 0x32, 0x01, 0x94])
        #expect(isPrem == .premiumCheck(isPremium: true, flags: 0x94))

        let devCode = SMP4000Protocol.decodeInputReport([0x8B, 0x00, 0x0F, 0xA0, 0x0E, 0x74, 0x0D, 0xAC, 0x00])
        #expect(devCode == .deviceCodeSMP(isSpeechOne: false, smpaCode: 4000, smptCode: 3700, smpCode: 3500))

        let serial = SMP4000Protocol.decodeInputReport([0x86, 0x30, 0x30, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35])
        #expect(serial == .serialNumber("00012345"))

        let fw = SMP4000Protocol.decodeInputReport([0x91, 0x00, 0x00, 0x47, 0x47, 0x04, 0x2E, 0x00, 0x47])
        if case let .firmware(info) = fw {
            #expect(info.mainMajor == 4)
            #expect(info.mainMinor == 46)
            #expect(info.rfVersion == 71)
            #expect(info.formattedMain == "4.46")
            #expect(info.formattedUSBOrRF == "4.71")
        } else {
            Issue.record("Expected firmware report")
        }

        let eventMode = SMP4000Protocol.decodeInputReport([0x8D, 0, 0, 0, 0, 0, 0, 0, 0x01])
        #expect(eventMode == .eventMode(.keyboard))

        let setHID = SMP4000Protocol.encodeSetEventMode(.hid)
        #expect(setHID == [0x0D, 0, 0, 0, 0, 0, 0, 0, 0x00])

        let sensor = SMP4000Protocol.decodeInputReport([0x9F, 0x12, 0x34, 0x56, 0, 0, 0, 0, 0])
        #expect(sensor == .sensorTelemetry("12:34:56"))
    }

    @Test("Decodes motion sensor and wireless status events")
    func decodeMotionAndWireless() {
        #expect(SMP4000Protocol.decodeInputReport([0x9E, 0, 0, 0, 0, 0, 0, 0, 0x01]) == .motion(.laidDown))
        #expect(SMP4000Protocol.decodeInputReport([0x9E, 0, 0, 0, 0, 0, 0, 0, 0x00]) == .motion(.pickedUp))

        if case let .wirelessStatus(status) = SMP4000Protocol.decodeInputReport([0x94, 0, 0, 0, 0, 0x5A, 0x03, 0, 0]) {
            #expect(status.byte5 == 0x5A)
            #expect(status.byte6 == 0x03)
        } else {
            Issue.record("Expected wireless status report")
        }
    }

    @Test("Resolves per-app profiles and roundtrips JSON configuration")
    func profileResolutionAndPersistence() throws {
        var cfg = AppConfiguration()
        let xcodeProfile = DriverProfile(
            name: "Xcode Coding",
            matchedBundleIdentifier: "com.apple.dt.Xcode",
            matchedAppName: "Xcode",
            bindings: [.f1: .keystroke(.cmdZ, holdWhilePressed: false)]
        )
        cfg.profiles.append(xcodeProfile)

        #expect(cfg.resolvedProfile(forFrontmostBundleID: "com.apple.dt.Xcode").id == xcodeProfile.id)
        #expect(cfg.resolvedProfile(forFrontmostBundleID: "com.apple.Safari").id == cfg.activeGlobalProfileID)

        let data = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(AppConfiguration.self, from: data)
        #expect(decoded == cfg)
    }

    @Test("Normalizes dBFS microphone VU levels smoothly across quiet and loud signals")
    @MainActor
    func audioLevelScaling() {
        #expect(SMP4000AudioEngine.normalizedLevel(fromRMS: 0) == 0)
        #expect(SMP4000AudioEngine.normalizedLevel(fromRMS: 0.01) > 0.2)
        #expect(SMP4000AudioEngine.normalizedLevel(fromRMS: 0.1) > 0.6)
        #expect(SMP4000AudioEngine.normalizedLevel(fromRMS: 1.0) == 1.0)
    }

    @Test("Computes hardware unity gain scalar from CoreAudio dB ranges")
    @MainActor
    func hardwareUnityGainCalculation() {
        // SMP4000 Mic preamp (+4..+29 dB) has no 0 dB point -> falls back to +11.5 dB (30%) nominal default
        #expect(SMP4000AudioEngine.scalarForTargetDB(0.0, minDB: 4.0, maxDB: 29.0) == nil)
        let state = SMP4000AudioState()
        #expect(state.inputUnityScalar == nil)
        #expect(abs(state.recommendedDefaultInputScalar - 0.30) < 0.001)

        // SMP4000 Speaker (-18..+12 dB) has exact 0.0 dB unity gain at 60% (0.60)
        let spkUnity = SMP4000AudioEngine.scalarForTargetDB(0.0, minDB: -18.0, maxDB: 12.0)
        #expect(spkUnity != nil && abs(spkUnity! - 0.60) < 0.001)
    }

    @Test("Persists cached USB topology cleanly in AppConfiguration JSON")
    func usbTopologyPersistence() throws {
        var cfg = AppConfiguration()
        cfg.lastUSBTopology = SMP4000USBTopologyRecord(
            deviceLocationID: 0x00102300,
            parentHubVendorID: 0x1234,
            parentHubProductID: 0x5678,
            parentHubLocationID: 0x00102000,
            parentHubName: "Generic USB2.0 Hub",
            portNumber: 3,
            supportsPerPortPower: true,
            lastSeenAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let data = try JSONEncoder().encode(cfg)
        let decoded = try JSONDecoder().decode(AppConfiguration.self, from: data)
        #expect(decoded.lastUSBTopology == cfg.lastUSBTopology)
        #expect(decoded.lastUSBTopology?.locationHex == "0x00102300")
        #expect(decoded.lastUSBTopology?.hubLocationHex == "0x00102000")
    }
}
