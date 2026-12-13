import Foundation

// MARK: - USB & HID Hardware Constants

public enum SMP4000USBConstants {
    public static let philipsVendorID: Int = 0x0911
    public static let smp4000ProductID: Int = 0x0C1D      // SpeechMike Premium Air (SMP4000 / SMP4010)
    public static let wiredProductID: Int = 0x0C1C        // SpeechMike III / Premium / Touch (wired)
    public static let speechOneProductID: Int = 0x0C1E    // SpeechOne / Ambient
    public static let browserModeProductID: Int = 0x0FA0  // Browser / Gamepad mode

    public static let supportedProductIDs: Set<Int> = [
        smp4000ProductID,
        wiredProductID,
        speechOneProductID,
        browserModeProductID,
    ]

    public static let vendorUsagePage: Int = 0xFFA0       // 65440
    public static let vendorUsage: Int = 0x0001
    public static let reportLength: Int = 9
}

// MARK: - Philips SpeechMike HID Opcodes

public enum SMP4000Opcode: UInt8, CaseIterable, Sendable, Codable {
    // Write / Set commands (bit 7 == 0)
    case setLED = 0x02
    case setEventMode = 0x0D

    // Read / Query / Async Event commands (bit 7 == 1)
    case buttonPressEvent = 0x80
    case getMouseSensitivity = 0x81
    case isSpeechMikePremium = 0x83
    case getSerialNumber = 0x86
    case getDeviceCodeSM3 = 0x87
    case getHardwareConfigA = 0x88
    case getDeviceCodeSMP = 0x8B
    case getHardwareConfigB = 0x8C
    case getEventMode = 0x8D
    case getPowerTimers = 0x8E
    case getHardwareFlagsA = 0x8F
    case getLinkState = 0x90
    case getFirmwareVersion = 0x91
    case getCustomTable = 0x92
    case wirelessStatusEvent = 0x94
    case getDeviceCodeSO = 0x96
    case getRFChannelA = 0x9A
    case getRFChannelB = 0x9B
    case getRFChannelC = 0x9C
    case motionEvent = 0x9E
    case getSensorTelemetry = 0x9F

    public var displayName: String {
        switch self {
        case .setLED: return "SET_LED"
        case .setEventMode: return "SET_EVENT_MODE"
        case .buttonPressEvent: return "BUTTON_EVENT"
        case .getMouseSensitivity: return "GET_TOUCH_SENS"
        case .isSpeechMikePremium: return "IS_PREMIUM"
        case .getSerialNumber: return "GET_SERIAL"
        case .getDeviceCodeSM3: return "GET_CODE_SM3"
        case .getHardwareConfigA: return "GET_CFG_A"
        case .getDeviceCodeSMP: return "GET_CODE_SMP"
        case .getHardwareConfigB: return "GET_CFG_B"
        case .getEventMode: return "GET_EVENT_MODE"
        case .getPowerTimers: return "GET_TIMERS"
        case .getHardwareFlagsA: return "GET_FLAGS_A"
        case .getLinkState: return "GET_LINK_STATE"
        case .getFirmwareVersion: return "GET_FIRMWARE"
        case .getCustomTable: return "GET_TABLE"
        case .wirelessStatusEvent: return "WIRELESS_STATUS"
        case .getDeviceCodeSO: return "GET_CODE_SO"
        case .getRFChannelA: return "GET_RF_A"
        case .getRFChannelB: return "GET_RF_B"
        case .getRFChannelC: return "GET_RF_C"
        case .motionEvent: return "MOTION_EVENT"
        case .getSensorTelemetry: return "GET_SENSOR_9F"
        }
    }

    public var isReadOnly: Bool {
        (rawValue & 0x80) != 0
    }
}

// MARK: - Device Model

public enum SMP4000DeviceModel: UInt16, Sendable, Codable, CaseIterable {
    case unknown = 0
    case lfh3200 = 3200
    case lfh3210 = 3210
    case lfh3220 = 3220
    case lfh3300 = 3300
    case lfh3310 = 3310
    case lfh3500 = 3500
    case lfh3510 = 3510
    case lfh3520 = 3520
    case lfh3600 = 3600
    case lfh3610 = 3610
    case smp3700 = 3700
    case smp3710 = 3710
    case smp3720 = 3720
    case smp3800 = 3800
    case smp3810 = 3810
    case smp4000 = 4000
    case smp4010 = 4010
    case ambientPSM5000 = 5000
    case speechOnePSM6000 = 6001

    public var displayName: String {
        switch self {
        case .smp4000: return "Philips SpeechMike Premium Air (SMP4000)"
        case .smp4010: return "Philips SpeechMike Premium Air Slider (SMP4010)"
        case .smp3700: return "Philips SpeechMike Premium Touch (SMP3700)"
        case .smp3710: return "Philips SpeechMike Premium Touch Slider (SMP3710)"
        case .smp3720: return "Philips SpeechMike Premium Touch PHI (SMP3720)"
        case .smp3800: return "Philips SpeechMike Premium Touch Barcode (SMP3800)"
        case .smp3810: return "Philips SpeechMike Premium Touch Barcode Slider (SMP3810)"
        case .lfh3500: return "Philips SpeechMike Premium (LFH3500)"
        case .lfh3510: return "Philips SpeechMike Premium Slider (LFH3510)"
        case .lfh3520: return "Philips SpeechMike Premium PHI (LFH3520)"
        case .lfh3600: return "Philips SpeechMike Premium Barcode (LFH3600)"
        case .lfh3610: return "Philips SpeechMike Premium Barcode Slider (LFH3610)"
        case .lfh3200: return "Philips SpeechMike III (LFH3200)"
        case .lfh3210: return "Philips SpeechMike III Slider (LFH3210)"
        case .lfh3220: return "Philips SpeechMike III PHI (LFH3220)"
        case .lfh3300: return "Philips SpeechMike III Barcode (LFH3300)"
        case .lfh3310: return "Philips SpeechMike III Barcode Slider (LFH3310)"
        case .ambientPSM5000: return "Philips SpeechMike Ambient (PSM5000)"
        case .speechOnePSM6000: return "Philips SpeechOne (PSM6000)"
        case .unknown: return "Philips SpeechMike (Unknown)"
        }
    }

    public var isWirelessAir: Bool {
        self == .smp4000 || self == .smp4010 || self == .ambientPSM5000 || self == .speechOnePSM6000
    }

    public var hasSlider: Bool {
        switch self {
        case .lfh3210, .lfh3220, .lfh3310, .lfh3510, .lfh3520, .lfh3610, .smp3710, .smp3720, .smp3810, .smp4010:
            return true
        default:
            return false
        }
    }
}

// MARK: - Hardware Event Mode

public enum SMP4000EventMode: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case hid = 0
    case keyboard = 1
    case browser = 2
    case windowsSR = 3
    case dragonForMac = 4
    case dragonForWindows = 5

    public var id: UInt8 { rawValue }

    public var displayName: String {
        switch self {
        case .hid: return "HID Event Mode"
        case .keyboard: return "Keyboard Mode"
        case .browser: return "Browser Mode"
        case .windowsSR: return "Windows Speech Recognition"
        case .dragonForMac: return "Dragon for Mac"
        case .dragonForWindows: return "Dragon for Windows"
        }
    }

    public var cliName: String {
        switch self {
        case .hid: return "hid"
        case .keyboard: return "keyboard"
        case .browser: return "browser"
        case .windowsSR: return "windows-sr"
        case .dragonForMac: return "dragon-mac"
        case .dragonForWindows: return "dragon-win"
        }
    }

    public var summary: String {
        switch self {
        case .hid: return "Full 9-byte vendor HID button, LED, and motion control (recommended for this driver)."
        case .keyboard: return "Hardware emits built-in USB keyboard shortcuts directly."
        case .browser: return "Exposes WebHID/Gamepad compatibility mode for browser dictation apps."
        case .windowsSR: return "Preset keystrokes for Windows Speech Recognition."
        case .dragonForMac: return "Legacy Dragon for Mac button mapping."
        case .dragonForWindows: return "Legacy Dragon NaturallySpeaking Windows mapping."
        }
    }

    public static func fromCLI(_ value: String) -> SMP4000EventMode? {
        let lower = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw = UInt8(lower), let mode = SMP4000EventMode(rawValue: raw) {
            return mode
        }
        return allCases.first { $0.cliName == lower }
    }
}

// MARK: - Buttons

public enum SMP4000Button: String, CaseIterable, Identifiable, Sendable, Codable, Hashable {
    case record
    case play
    case rewind
    case fastForward
    case eolPrio
    case instruction
    case insertOverwrite
    case f1
    case f2
    case f3
    case f4
    case command
    case stop
    case scanEnd
    case scanSuccess

    public var id: String { rawValue }

    /// Standard 12 push-buttons physically present on the SMP4000 handheld.
    public static let smp4000PhysicalButtons: [SMP4000Button] = [
        .eolPrio,
        .instruction,
        .insertOverwrite,
        .record,
        .rewind,
        .fastForward,
        .play,
        .f1,
        .f2,
        .f3,
        .f4,
        .command,
    ]

    /// Bit position inside the little-endian 16-bit button bitmask at report bytes [7..8].
    public var bitMask: UInt16 {
        switch self {
        case .scanEnd:         return 1 << 0   // byte 7: 0x01
        case .f1:              return 1 << 1   // byte 7: 0x02
        case .f2:              return 1 << 2   // byte 7: 0x04
        case .f3:              return 1 << 3   // byte 7: 0x08
        case .f4:              return 1 << 4   // byte 7: 0x10
        case .command:         return 1 << 5   // byte 7: 0x20 (rear trigger)
        case .scanSuccess:     return 1 << 7   // byte 7: 0x80
        case .record:          return 1 << 8   // byte 8: 0x01
        case .stop:            return 1 << 9   // byte 8: 0x02
        case .play:            return 1 << 10  // byte 8: 0x04
        case .fastForward:     return 1 << 11  // byte 8: 0x08
        case .rewind:          return 1 << 12  // byte 8: 0x10
        case .eolPrio:         return 1 << 13  // byte 8: 0x20
        case .insertOverwrite: return 1 << 14  // byte 8: 0x40
        case .instruction:     return 1 << 15  // byte 8: 0x80
        }
    }

    public var displayName: String {
        switch self {
        case .record: return "Record"
        case .play: return "Play / Pause"
        case .rewind: return "Rewind"
        case .fastForward: return "Fast Forward"
        case .eolPrio: return "EoL / Priority"
        case .instruction: return "Instruction (i)"
        case .insertOverwrite: return "Insert / Overwrite"
        case .f1: return "F1"
        case .f2: return "F2"
        case .f3: return "F3"
        case .f4: return "F4"
        case .command: return "Command (Rear Trigger)"
        case .stop: return "Stop (Slider)"
        case .scanEnd: return "Barcode Scan End"
        case .scanSuccess: return "Barcode Scan OK"
        }
    }

    public var shortLabel: String {
        switch self {
        case .record: return "REC"
        case .play: return "PLAY"
        case .rewind: return "REW"
        case .fastForward: return "FF"
        case .eolPrio: return "EoL"
        case .instruction: return "i"
        case .insertOverwrite: return "INS/OVR"
        case .f1: return "F1"
        case .f2: return "F2"
        case .f3: return "F3"
        case .f4: return "F4"
        case .command: return "CMD"
        case .stop: return "STOP"
        case .scanEnd: return "SCAN"
        case .scanSuccess: return "OK"
        }
    }

    public var symbolName: String {
        switch self {
        case .record: return "record.circle.fill"
        case .play: return "playpause.fill"
        case .rewind: return "backward.fill"
        case .fastForward: return "forward.fill"
        case .eolPrio: return "flag.fill"
        case .instruction: return "info.circle.fill"
        case .insertOverwrite: return "character.cursor.ibeam"
        case .f1: return "1.square.fill"
        case .f2: return "2.square.fill"
        case .f3: return "3.square.fill"
        case .f4: return "4.square.fill"
        case .command: return "command.square.fill"
        case .stop: return "stop.fill"
        case .scanEnd: return "barcode"
        case .scanSuccess: return "checkmark.seal.fill"
        }
    }
}

// MARK: - LEDs

public enum SMP4000LED: Int, CaseIterable, Identifiable, Sendable, Codable, Hashable {
    case recordGreen = 0
    case recordRed = 1
    case instructionGreen = 2
    case instructionRed = 3
    case insertOverwriteGreen = 4
    case insertOverwriteRed = 5
    case f1 = 6
    case f2 = 7
    case f3 = 8
    case f4 = 9

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .recordGreen: return "Record LED (Green)"
        case .recordRed: return "Record LED (Red)"
        case .instructionGreen: return "Instruction LED (Green)"
        case .instructionRed: return "Instruction LED (Red)"
        case .insertOverwriteGreen: return "Ins/Ovr LED (Green)"
        case .insertOverwriteRed: return "Ins/Ovr LED (Red)"
        case .f1: return "F1 LED"
        case .f2: return "F2 LED"
        case .f3: return "F3 LED"
        case .f4: return "F4 LED"
        }
    }

    public var cliName: String {
        switch self {
        case .recordGreen: return "rec-green"
        case .recordRed: return "rec-red"
        case .instructionGreen: return "instr-green"
        case .instructionRed: return "instr-red"
        case .insertOverwriteGreen: return "ins-green"
        case .insertOverwriteRed: return "ins-red"
        case .f1: return "f1"
        case .f2: return "f2"
        case .f3: return "f3"
        case .f4: return "f4"
        }
    }

    public static func fromCLI(_ str: String) -> SMP4000LED? {
        allCases.first { $0.cliName == str.lowercased() }
    }
}

public enum SMP4000LEDMode: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case off = 0
    case blinkSlow = 1
    case blinkFast = 2
    case on = 3

    public var id: UInt8 { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .blinkSlow: return "Slow"
        case .blinkFast: return "Fast"
        case .on: return "On"
        }
    }

    public var cliName: String {
        switch self {
        case .off: return "off"
        case .blinkSlow: return "slow"
        case .blinkFast: return "fast"
        case .on: return "on"
        }
    }

    public static func fromCLI(_ str: String) -> SMP4000LEDMode? {
        switch str.lowercased() {
        case "off", "0": return .off
        case "slow", "blink-slow", "1": return .blinkSlow
        case "fast", "blink-fast", "2": return .blinkFast
        case "on", "solid", "3": return .on
        default: return nil
        }
    }
}

public enum SMP4000LEDPreset: String, CaseIterable, Identifiable, Sendable, Codable {
    case off
    case recordOverwrite
    case recordInsert
    case standbyOverwrite
    case standbyInsert
    case muted
    case ready
    case allOn

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "All Off"
        case .recordOverwrite: return "Recording (Red)"
        case .recordInsert: return "Record Insert (Green)"
        case .standbyOverwrite: return "Standby (Red Blink)"
        case .standbyInsert: return "Standby Insert (Green Blink)"
        case .muted: return "Mic Muted (Ins Red)"
        case .ready: return "Ready (Rec Green)"
        case .allOn: return "Test All LEDs"
        }
    }

    public var state: SMP4000LEDState {
        var s = SMP4000LEDState()
        switch self {
        case .off:
            break
        case .recordOverwrite:
            s[.recordRed] = .on
        case .recordInsert:
            s[.recordGreen] = .on
            s[.insertOverwriteGreen] = .on
        case .standbyOverwrite:
            s[.recordRed] = .blinkSlow
        case .standbyInsert:
            s[.recordGreen] = .blinkSlow
            s[.insertOverwriteGreen] = .blinkSlow
        case .muted:
            s[.insertOverwriteRed] = .on
            s[.instructionRed] = .blinkSlow
        case .ready:
            s[.recordGreen] = .on
        case .allOn:
            for led in SMP4000LED.allCases {
                s[led] = .on
            }
        }
        return s
    }
}

public struct SMP4000LEDState: Equatable, Sendable, Codable {
    public var modes: [SMP4000LED: SMP4000LEDMode]

    public init(_ initial: [SMP4000LED: SMP4000LEDMode] = [:]) {
        var full: [SMP4000LED: SMP4000LEDMode] = [:]
        for led in SMP4000LED.allCases {
            full[led] = initial[led] ?? .off
        }
        self.modes = full
    }

    public subscript(_ led: SMP4000LED) -> SMP4000LEDMode {
        get { modes[led] ?? .off }
        set { modes[led] = newValue }
    }

    /// Encodes the 10-channel LED matrix into the exact 9-byte Philips SET_LED (`0x02`) HID output report.
    public func encodeReport() -> [UInt8] {
        var report = [UInt8](repeating: 0, count: SMP4000USBConstants.reportLength)
        report[0] = SMP4000Opcode.setLED.rawValue

        // Byte 6 (payload byte 5): Record G/R + Instruction G/R
        report[6] |= (self[.recordGreen].rawValue & 0x03) << 0
        report[6] |= (self[.recordRed].rawValue & 0x03) << 2
        report[6] |= (self[.instructionGreen].rawValue & 0x03) << 4
        report[6] |= (self[.instructionRed].rawValue & 0x03) << 6

        // Byte 7 (payload byte 6): Ins/Ovr G/R
        report[7] |= (self[.insertOverwriteGreen].rawValue & 0x03) << 4
        report[7] |= (self[.insertOverwriteRed].rawValue & 0x03) << 6

        // Byte 8 (payload byte 7): F4, F3, F2, F1
        report[8] |= (self[.f4].rawValue & 0x03) << 0
        report[8] |= (self[.f3].rawValue & 0x03) << 2
        report[8] |= (self[.f2].rawValue & 0x03) << 4
        report[8] |= (self[.f1].rawValue & 0x03) << 6

        return report
    }
}

// MARK: - Motion, Wireless & Hardware Telemetry

public enum SMP4000MotionState: String, Sendable, Codable {
    case unknown
    case pickedUp
    case laidDown

    public var displayName: String {
        switch self {
        case .unknown: return "Unknown"
        case .pickedUp: return "In Hand (Picked Up)"
        case .laidDown: return "On Desk (Laid Down)"
        }
    }
}

public struct SMP4000FirmwareInfo: Equatable, Sendable, Codable {
    public let mainMajor: UInt8
    public let mainMinor: UInt8
    public let rfVersion: UInt8
    public let dockVersion: UInt8
    public let rawBytes: [UInt8]

    public var formattedMain: String {
        String(format: "%d.%02d", mainMajor, mainMinor)
    }

    public var formattedUSBOrRF: String {
        String(format: "%d.%02d", mainMajor, rfVersion)
    }

    public var summary: String {
        if rfVersion > 0 && rfVersion != mainMinor {
            return "v\(formattedUSBOrRF) (Core v\(formattedMain))"
        }
        return "v\(formattedMain)"
    }
}

public struct SMP4000WirelessStatus: Equatable, Sendable, Codable {
    public let byte5: UInt8
    public let byte6: UInt8
    public let rawBytes: [UInt8]
    public let receivedAt: Date

    public init(byte5: UInt8, byte6: UInt8, rawBytes: [UInt8], receivedAt: Date = Date()) {
        self.byte5 = byte5
        self.byte6 = byte6
        self.rawBytes = rawBytes
        self.receivedAt = receivedAt
    }

    public var hexSummary: String {
        String(format: "B5=0x%02X B6=0x%02X", byte5, byte6)
    }
}

public struct SMP4000DeviceIdentity: Equatable, Sendable, Codable {
    public var vendorID: Int
    public var productID: Int
    public var productName: String
    public var usbBCDVersion: Int
    public var model: SMP4000DeviceModel
    public var deviceCode: UInt16
    public var serialNumber: String?
    public var firmware: SMP4000FirmwareInfo?
    public var sensorTelemetryHex: String?
    public var isPremiumSeries: Bool

    public var formattedUSBBCD: String {
        let major = (usbBCDVersion >> 8) & 0xFF
        let minor = usbBCDVersion & 0xFF
        return String(format: "%d.%02X", major, minor)
    }
}

public struct SMP4000PacketRecord: Identifiable, Equatable, Sendable {
    public enum Direction: String, Sendable {
        case incoming = "IN"
        case outgoing = "OUT"
    }

    public let id: UUID
    public let timestamp: Date
    public let direction: Direction
    public let bytes: [UInt8]
    public let decodedSummary: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        direction: Direction,
        bytes: [UInt8],
        decodedSummary: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.bytes = bytes
        self.decodedSummary = decodedSummary
    }

    public var hexString: String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public var opcode: SMP4000Opcode? {
        bytes.first.flatMap(SMP4000Opcode.init(rawValue:))
    }
}

// MARK: - Protocol Codec (Pure, Deterministic, Unit-Tested)

public enum SMP4000DecodedReport: Equatable, Sendable {
    case buttons(bitmask: UInt16, pressed: Set<SMP4000Button>)
    case motion(SMP4000MotionState)
    case wirelessStatus(SMP4000WirelessStatus)
    case eventMode(SMP4000EventMode)
    case serialNumber(String)
    case firmware(SMP4000FirmwareInfo)
    case premiumCheck(isPremium: Bool, flags: UInt8)
    case deviceCodeSMP(isSpeechOne: Bool, smpaCode: UInt16, smptCode: UInt16, smpCode: UInt16)
    case deviceCodeSM3(UInt16)
    case deviceCodeSpeechOne(UInt16, ambientCode: UInt16)
    case sensorTelemetry(String)
    case registerResponse(opcode: UInt8, payload: [UInt8])
}

public enum SMP4000Protocol {
    /// Builds a padded 9-byte HID output report for a command opcode and optional payload bytes.
    public static func encodeCommand(_ opcode: UInt8, payload: [UInt8] = []) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: SMP4000USBConstants.reportLength)
        report[0] = opcode
        let count = min(payload.count, SMP4000USBConstants.reportLength - 1)
        for i in 0..<count {
            report[i + 1] = payload[i]
        }
        return report
    }

    public static func encodeCommand(_ opcode: SMP4000Opcode, payload: [UInt8] = []) -> [UInt8] {
        encodeCommand(opcode.rawValue, payload: payload)
    }

    public static func encodeSetEventMode(_ mode: SMP4000EventMode) -> [UInt8] {
        encodeCommand(.setEventMode, payload: [0, 0, 0, 0, 0, 0, 0, mode.rawValue])
    }

    public static func decodeButtonBitmask(from report: [UInt8]) -> UInt16 {
        guard report.count >= 9 else { return 0 }
        return UInt16(report[7]) | (UInt16(report[8]) << 8)
    }

    public static func buttons(from bitmask: UInt16) -> Set<SMP4000Button> {
        var result = Set<SMP4000Button>()
        for button in SMP4000Button.allCases {
            if (bitmask & button.bitMask) != 0 {
                result.insert(button)
            }
        }
        return result
    }

    public static func decodeInputReport(_ bytes: [UInt8]) -> SMP4000DecodedReport {
        guard bytes.count >= SMP4000USBConstants.reportLength else {
            return .registerResponse(opcode: bytes.first ?? 0, payload: Array(bytes.dropFirst()))
        }

        let cmd = bytes[0]
        switch SMP4000Opcode(rawValue: cmd) {
        case .buttonPressEvent:
            let mask = decodeButtonBitmask(from: bytes)
            return .buttons(bitmask: mask, pressed: buttons(from: mask))

        case .motionEvent:
            let state: SMP4000MotionState = (bytes[8] == 0x01) ? .laidDown : .pickedUp
            return .motion(state)

        case .wirelessStatusEvent:
            return .wirelessStatus(SMP4000WirelessStatus(byte5: bytes[5], byte6: bytes[6], rawBytes: bytes))

        case .getEventMode:
            if let mode = SMP4000EventMode(rawValue: bytes[8]) {
                return .eventMode(mode)
            }
            return .registerResponse(opcode: cmd, payload: Array(bytes[1..<9]))

        case .getSerialNumber:
            let asciiBytes = bytes[1..<9].filter { $0 >= 0x20 && $0 <= 0x7E }
            let serial = String(bytes: asciiBytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .serialNumber(serial)

        case .getFirmwareVersion:
            let fw = SMP4000FirmwareInfo(
                mainMajor: bytes[5],
                mainMinor: bytes[6],
                rfVersion: bytes[8],
                dockVersion: bytes[3],
                rawBytes: bytes
            )
            return .firmware(fw)

        case .isSpeechMikePremium:
            let flags = bytes[8]
            return .premiumCheck(isPremium: (flags & 0x80) != 0, flags: flags)

        case .getDeviceCodeSMP:
            let isSO = bytes[1] != 0
            let smpa = (UInt16(bytes[2]) << 8) | UInt16(bytes[3])
            let smpt = (UInt16(bytes[4]) << 8) | UInt16(bytes[5])
            let smp  = (UInt16(bytes[6]) << 8) | UInt16(bytes[7])
            return .deviceCodeSMP(isSpeechOne: isSO, smpaCode: smpa, smptCode: smpt, smpCode: smp)

        case .getDeviceCodeSM3:
            let code = (UInt16(bytes[7]) << 8) | UInt16(bytes[8])
            return .deviceCodeSM3(code)

        case .getDeviceCodeSO:
            let soCode = (UInt16(bytes[7]) << 8) | UInt16(bytes[8])
            let ambientCode = (UInt16(bytes[5]) << 8) | UInt16(bytes[6])
            return .deviceCodeSpeechOne(soCode, ambientCode: ambientCode)

        case .getSensorTelemetry:
            let hex = bytes[1...3].map { String(format: "%02X", $0) }.joined(separator: ":")
            return .sensorTelemetry(hex)

        default:
            return .registerResponse(opcode: cmd, payload: Array(bytes[1..<9]))
        }
    }

    public static func describeReport(_ bytes: [UInt8], direction: SMP4000PacketRecord.Direction) -> String {
        guard let first = bytes.first else { return "Empty report" }
        if direction == .outgoing {
            switch SMP4000Opcode(rawValue: first) {
            case .setLED:
                return "SET_LED [Rec/Instr=0x\(hex(bytes, 6)) Ins=0x\(hex(bytes, 7)) F1-4=0x\(hex(bytes, 8))]"
            case .setEventMode:
                let modeName = bytes.count >= 9 ? (SMP4000EventMode(rawValue: bytes[8])?.displayName ?? "0x\(hex(bytes, 8))") : "?"
                return "SET_EVENT_MODE -> \(modeName)"
            case let op?:
                return "\(op.displayName) (0x\(String(format: "%02X", first)))"
            case nil:
                return "RAW OUT 0x\(String(format: "%02X", first))"
            }
        } else {
            switch decodeInputReport(bytes) {
            case let .buttons(bitmask, pressed):
                if pressed.isEmpty {
                    return "BUTTONS Released (0x0000)"
                }
                let names = pressed.map(\.shortLabel).sorted().joined(separator: "+")
                return "BUTTONS \(names) (0x\(String(format: "%04X", bitmask)))"
            case let .motion(state):
                return "MOTION \(state.displayName)"
            case let .wirelessStatus(status):
                return "WIRELESS_STATUS \(status.hexSummary)"
            case let .eventMode(mode):
                return "EVENT_MODE \(mode.displayName)"
            case let .serialNumber(serial):
                return "SERIAL #\(serial)"
            case let .firmware(fw):
                return "FIRMWARE \(fw.summary)"
            case let .premiumCheck(isPremium, flags):
                return "IS_PREMIUM=\(isPremium) (0x\(String(format: "%02X", flags)))"
            case let .deviceCodeSMP(_, smpa, smpt, smp):
                return "DEVICE_CODE SMP=\(max(smpa, max(smpt, smp))) [Air=\(smpa), Touch=\(smpt), Prem=\(smp)]"
            case let .deviceCodeSM3(code):
                return "DEVICE_CODE_SM3 \(code)"
            case let .deviceCodeSpeechOne(so, ambient):
                return "DEVICE_CODE_SO \(so) (Ambient=\(ambient))"
            case let .sensorTelemetry(hex):
                return "SENSOR_9F \(hex)"
            case let .registerResponse(opcode, _):
                let name = SMP4000Opcode(rawValue: opcode)?.displayName ?? String(format: "0x%02X", opcode)
                return "\(name) reply"
            }
        }
    }

    private static func hex(_ bytes: [UInt8], _ index: Int) -> String {
        guard index < bytes.count else { return "00" }
        return String(format: "%02X", bytes[index])
    }
}
