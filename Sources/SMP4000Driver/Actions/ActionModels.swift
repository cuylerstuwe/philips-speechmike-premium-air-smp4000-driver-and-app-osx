import Carbon.HIToolbox
import CoreGraphics
import Foundation

// MARK: - Keystroke Representation

public struct KeyCombo: Equatable, Hashable, Codable, Sendable {
    public var keyCode: UInt16
    public var command: Bool
    public var option: Bool
    public var control: Bool
    public var shift: Bool

    public init(
        keyCode: UInt16,
        command: Bool = false,
        option: Bool = false,
        control: Bool = false,
        shift: Bool = false
    ) {
        self.keyCode = keyCode
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }

    public var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if command { flags.insert(.maskCommand) }
        if option { flags.insert(.maskAlternate) }
        if control { flags.insert(.maskControl) }
        if shift { flags.insert(.maskShift) }
        return flags
    }

    public var displayString: String {
        var parts: [String] = []
        if control { parts.append("⌃") }
        if option { parts.append("⌥") }
        if shift { parts.append("⇧") }
        if command { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined()
    }

    public static let optionSpace = KeyCombo(keyCode: UInt16(kVK_Space), option: true)
    public static let returnKey = KeyCombo(keyCode: UInt16(kVK_Return))
    public static let escapeKey = KeyCombo(keyCode: UInt16(kVK_Escape))
    public static let cmdZ = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), command: true)
    public static let shiftCmdZ = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), command: true, shift: true)
    public static let cmdC = KeyCombo(keyCode: UInt16(kVK_ANSI_C), command: true)
    public static let cmdV = KeyCombo(keyCode: UInt16(kVK_ANSI_V), command: true)
    public static let deleteKey = KeyCombo(keyCode: UInt16(kVK_Delete))
    public static let leftArrow = KeyCombo(keyCode: UInt16(kVK_LeftArrow))
    public static let rightArrow = KeyCombo(keyCode: UInt16(kVK_RightArrow))
    public static let f13 = KeyCombo(keyCode: UInt16(kVK_F13))

    public static func keyName(for code: UInt16) -> String {
        switch Int(code) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Grave: return "`"
        default: return "Key(\(code))"
        }
    }
}

// MARK: - Media Actions

public enum MediaKeyAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case playPause
    case nextTrack
    case previousTrack
    case volumeUp
    case volumeDown
    case mute

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .playPause: return "Media Play / Pause"
        case .nextTrack: return "Next Track"
        case .previousTrack: return "Previous Track"
        case .volumeUp: return "System Volume Up"
        case .volumeDown: return "System Volume Down"
        case .mute: return "System Mute"
        }
    }
}

// MARK: - Button Actions

public enum ButtonAction: Equatable, Codable, Sendable {
    case none
    case dictationPushToTalk
    case dictationToggle
    case keystroke(KeyCombo, holdWhilePressed: Bool)
    case toggleMicMute
    case toggleSpeakerMute
    case setDefaultMicSpeechMike
    case mediaKey(MediaKeyAction)
    case insertText(String)
    case shellCommand(String)
    case launchApp(bundleIdentifier: String, displayName: String)
    case ledPreset(SMP4000LEDPreset)

    public var displayName: String {
        switch self {
        case .none:
            return "Unassigned"
        case .dictationPushToTalk:
            return "Dictation (Push-to-Talk)"
        case .dictationToggle:
            return "Dictation (Toggle On/Off)"
        case let .keystroke(combo, hold):
            return hold ? "Hold Key: \(combo.displayString)" : "Shortcut: \(combo.displayString)"
        case .toggleMicMute:
            return "Toggle SpeechMike Mic Mute"
        case .toggleSpeakerMute:
            return "Toggle SpeechMike Speaker Mute"
        case .setDefaultMicSpeechMike:
            return "Set SpeechMike as Default Mic"
        case let .mediaKey(media):
            return media.displayName
        case let .insertText(text):
            let clipped = text.count > 20 ? String(text.prefix(20)) + "…" : text
            return "Insert Text: \"\(clipped)\""
        case let .shellCommand(cmd):
            let clipped = cmd.count > 24 ? String(cmd.prefix(24)) + "…" : cmd
            return "Run Shell: \(clipped)"
        case let .launchApp(_, name):
            return "Open App: \(name)"
        case let .ledPreset(preset):
            return "LED Preset: \(preset.displayName)"
        }
    }

    public var categoryTag: String {
        switch self {
        case .none: return "None"
        case .dictationPushToTalk, .dictationToggle: return "Dictation"
        case .keystroke: return "Shortcut"
        case .toggleMicMute, .toggleSpeakerMute, .setDefaultMicSpeechMike: return "Audio"
        case .mediaKey: return "Media"
        case .insertText: return "Macro"
        case .shellCommand: return "Shell"
        case .launchApp: return "App"
        case .ledPreset: return "LED"
        }
    }
}

// MARK: - Profiles

public struct DriverProfile: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// Empty or nil means Global Fallback Profile; otherwise matches NSRunningApplication.bundleIdentifier.
    public var matchedBundleIdentifier: String?
    public var matchedAppName: String?
    public var bindings: [SMP4000Button: ButtonAction]

    public init(
        id: UUID = UUID(),
        name: String,
        matchedBundleIdentifier: String? = nil,
        matchedAppName: String? = nil,
        bindings: [SMP4000Button: ButtonAction] = [:]
    ) {
        self.id = id
        self.name = name
        self.matchedBundleIdentifier = matchedBundleIdentifier
        self.matchedAppName = matchedAppName
        self.bindings = bindings
    }

    public func action(for button: SMP4000Button) -> ButtonAction {
        bindings[button] ?? .none
    }

    public static func defaultDictationProfile() -> DriverProfile {
        DriverProfile(
            name: "Global · Dictation Pro",
            bindings: [
                .record: .dictationPushToTalk,
                .command: .dictationToggle,
                .play: .keystroke(.returnKey, holdWhilePressed: false),
                .insertOverwrite: .toggleMicMute,
                .rewind: .keystroke(.cmdZ, holdWhilePressed: false),
                .fastForward: .keystroke(.shiftCmdZ, holdWhilePressed: false),
                .eolPrio: .insertText("\n"),
                .instruction: .keystroke(.cmdC, holdWhilePressed: false),
                .f1: .keystroke(.cmdV, holdWhilePressed: false),
                .f2: .keystroke(.deleteKey, holdWhilePressed: false),
                .f3: .mediaKey(.playPause),
                .f4: .setDefaultMicSpeechMike,
            ]
        )
    }

    public static func mediaStudioProfile() -> DriverProfile {
        DriverProfile(
            name: "Media & Meeting Controls",
            bindings: [
                .record: .toggleMicMute,
                .command: .dictationPushToTalk,
                .play: .mediaKey(.playPause),
                .rewind: .mediaKey(.previousTrack),
                .fastForward: .mediaKey(.nextTrack),
                .insertOverwrite: .toggleSpeakerMute,
                .eolPrio: .mediaKey(.mute),
                .instruction: .setDefaultMicSpeechMike,
                .f1: .ledPreset(.ready),
                .f2: .ledPreset(.muted),
                .f3: .ledPreset(.off),
                .f4: .keystroke(.escapeKey, holdWhilePressed: false),
            ]
        )
    }
}

// MARK: - Motion Sensor & Dictation Settings

public struct MotionAutomationConfig: Equatable, Codable, Sendable {
    public var enabled: Bool = true
    public var muteMicWhenLaidDown: Bool = false
    public var unmuteMicWhenPickedUp: Bool = true
    public var stopDictationWhenLaidDown: Bool = true
    public var showLEDStatusOnDesk: Bool = true

    public init() {}
}

public enum DictationBackend: String, CaseIterable, Identifiable, Codable, Sendable {
    case externalAppBridge
    case appleSpeechOnDevice

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .externalAppBridge: return "External Dictation App (VoiceInk / MacWhisper / TypeWhisper / Custom)"
        case .appleSpeechOnDevice: return "Built-in Apple Speech (On-Device)"
        }
    }
}

public enum ExternalHotkeyBehavior: String, CaseIterable, Identifiable, Codable, Sendable {
    case holdKeyWhileTalking
    case pressToStartAndPressToStop

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .holdKeyWhileTalking: return "Hold Hotkey (Push-to-Talk)"
        case .pressToStartAndPressToStop: return "Tap Hotkey Start / Tap Hotkey Stop"
        }
    }
}

public struct DictationConfig: Equatable, Codable, Sendable {
    public var backend: DictationBackend = .externalAppBridge
    public var externalAppName: String = "MacWhisper"
    public var externalHotkey: KeyCombo = .optionSpace
    public var externalHotkeyBehavior: ExternalHotkeyBehavior = .pressToStartAndPressToStop
    public var autoSwitchMicToSpeechMike: Bool = true
    public var syncLEDWithDictationState: Bool = true
    public var showFloatingHUD: Bool = true
    public var appleSpeechLocaleIdentifier: String = Locale.current.identifier
    public var preferOnDeviceRecognition: Bool = true
    public var autoPasteAppleSpeechResult: Bool = true

    public init() {}
}

// MARK: - Complete Persistent App Configuration

public struct AppConfiguration: Equatable, Codable, Sendable {
    public var autoSwitchToHIDMode: Bool = true
    public var restoreEventModeOnQuit: Bool = false
    public var syncLEDWithMicMute: Bool = true
    public var activeGlobalProfileID: UUID
    public var enablePerAppAutoSwitch: Bool = true
    public var profiles: [DriverProfile]
    public var motionAutomation: MotionAutomationConfig = MotionAutomationConfig()
    public var dictation: DictationConfig = DictationConfig()
    public var lastUSBTopology: SMP4000USBTopologyRecord? = nil

    public init() {
        let primary = DriverProfile.defaultDictationProfile()
        let secondary = DriverProfile.mediaStudioProfile()
        self.activeGlobalProfileID = primary.id
        self.profiles = [primary, secondary]
    }

    public func resolvedProfile(forFrontmostBundleID bundleID: String?) -> DriverProfile {
        if enablePerAppAutoSwitch, let bundleID, !bundleID.isEmpty {
            if let matched = profiles.first(where: { $0.matchedBundleIdentifier == bundleID }) {
                return matched
            }
        }
        if let active = profiles.first(where: { $0.id == activeGlobalProfileID }) {
            return active
        }
        return profiles.first ?? DriverProfile.defaultDictationProfile()
    }
}

// MARK: - Persistence Store

public enum ConfigurationStore {
    public static var configURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("SpeechMikeAir", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    public static func load() -> AppConfiguration {
        let url = configURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            return AppConfiguration()
        }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(AppConfiguration.self, from: data)
        } catch {
            return AppConfiguration()
        }
    }

    public static func save(_ config: AppConfiguration) {
        let url = configURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: url, options: .atomic)
        } catch {
            // Silently ignore write failures in non-writable sandboxes
        }
    }
}
