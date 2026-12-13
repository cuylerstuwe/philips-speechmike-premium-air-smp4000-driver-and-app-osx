import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Dispatches OS-level keyboard shortcuts, media keys, text insertion, shell scripts, and app launches.
@MainActor
public final class ActionExecutor {
    public init() {}

    public var canPostEvents: Bool {
        AXIsProcessTrusted() || CGPreflightPostEventAccess()
    }

    // MARK: - Keystrokes

    /// Sends a proper macOS HID shortcut sequence using `.flagsChanged` for modifier keys
    /// and `.keyDown` / `.keyUp` for the target key so global hotkey listeners (VoiceInk,
    /// MacWhisper, TypeWhisper, Carbon RegisterEventHotKey, CGEventTap) reliably catch it.
    @discardableResult
    public func sendKeyTap(_ combo: KeyCombo) -> Bool {
        guard canPostEvents else {
            DriverLogger.log("ActionExecutor", "Blocked sendKeyTap(\(combo.displayString)): Accessibility/PostEvent not granted (AX=\(AXIsProcessTrusted()), Post=\(CGPreflightPostEventAccess()))")
            return false
        }

        let modifiers = modifierKeySpecs(for: combo)
        let flags = combo.cgFlags
        let keyCode = combo.keyCode
        let label = combo.displayString

        DriverLogger.log("ActionExecutor", "Dispatching sendKeyTap(\(label)) keyCode=\(keyCode) flags=0x\(String(flags.rawValue, radix: 16))")

        DispatchQueue.global(qos: .userInteractive).async {
            guard let source = CGEventSource(stateID: .combinedSessionState) else { return }

            // 1. Press modifiers with proper .flagsChanged events
            var runningFlags: CGEventFlags = []
            for spec in modifiers {
                runningFlags.insert(spec.flag)
                if let ev = CGEvent(keyboardEventSource: source, virtualKey: spec.keyCode, keyDown: true) {
                    ev.type = .flagsChanged
                    ev.flags = runningFlags
                    ev.post(tap: .cghidEventTap)
                }
            }
            if !modifiers.isEmpty {
                Thread.sleep(forTimeInterval: 0.020)
            }

            // 2. Press target key with full modifier flags
            if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) {
                down.flags = flags
                down.post(tap: .cghidEventTap)
            }

            Thread.sleep(forTimeInterval: 0.045)

            // 3. Release target key
            if let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
                up.flags = flags
                up.post(tap: .cghidEventTap)
            }

            // 4. Release modifiers with proper .flagsChanged events
            if !modifiers.isEmpty {
                Thread.sleep(forTimeInterval: 0.020)
                for spec in modifiers.reversed() {
                    runningFlags.remove(spec.flag)
                    if let ev = CGEvent(keyboardEventSource: source, virtualKey: spec.keyCode, keyDown: false) {
                        ev.type = .flagsChanged
                        ev.flags = runningFlags
                        ev.post(tap: .cghidEventTap)
                    }
                }
            }
        }
        return true
    }

    @discardableResult
    public func sendKeyEvent(_ combo: KeyCombo, keyDown: Bool) -> Bool {
        guard canPostEvents else {
            DriverLogger.log("ActionExecutor", "Blocked sendKeyEvent(\(combo.displayString), down=\(keyDown)): Accessibility/PostEvent not granted")
            return false
        }
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return false }

        let modifiers = modifierKeySpecs(for: combo)
        let flags = combo.cgFlags

        if keyDown {
            var runningFlags: CGEventFlags = []
            for spec in modifiers {
                runningFlags.insert(spec.flag)
                if let ev = CGEvent(keyboardEventSource: source, virtualKey: spec.keyCode, keyDown: true) {
                    ev.type = .flagsChanged
                    ev.flags = runningFlags
                    ev.post(tap: .cghidEventTap)
                }
            }
            if let ev = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: true) {
                ev.flags = flags
                ev.post(tap: .cghidEventTap)
            }
        } else {
            if let ev = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: false) {
                ev.flags = flags
                ev.post(tap: .cghidEventTap)
            }
            var runningFlags = flags
            for spec in modifiers.reversed() {
                runningFlags.remove(spec.flag)
                if let ev = CGEvent(keyboardEventSource: source, virtualKey: spec.keyCode, keyDown: false) {
                    ev.type = .flagsChanged
                    ev.flags = runningFlags
                    ev.post(tap: .cghidEventTap)
                }
            }
        }
        return true
    }

    private struct ModifierSpec: Sendable {
        let keyCode: CGKeyCode
        let flag: CGEventFlags
    }

    private func modifierKeySpecs(for combo: KeyCombo) -> [ModifierSpec] {
        var list: [ModifierSpec] = []
        if combo.control { list.append(ModifierSpec(keyCode: CGKeyCode(kVK_Control), flag: .maskControl)) }
        if combo.option { list.append(ModifierSpec(keyCode: CGKeyCode(kVK_Option), flag: .maskAlternate)) }
        if combo.shift { list.append(ModifierSpec(keyCode: CGKeyCode(kVK_Shift), flag: .maskShift)) }
        if combo.command { list.append(ModifierSpec(keyCode: CGKeyCode(kVK_Command), flag: .maskCommand)) }
        return list
    }

    // MARK: - Text Insertion (Clipboard-Preserving Paste)

    @discardableResult
    public func insertText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }

        if text == "\n" {
            return sendKeyTap(.returnKey)
        }

        let pasteboard = NSPasteboard.general
        let previousItems = pasteboard.pasteboardItems?.compactMap { item -> [NSPasteboard.PasteboardType: Data]? in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict.isEmpty ? nil : dict
        } ?? []

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard canPostEvents else {
            DriverLogger.log("ActionExecutor", "Copied text to clipboard (Accessibility missing for Cmd+V)")
            return false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.sendKeyTap(.cmdV)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) {
                guard !previousItems.isEmpty else { return }
                let pb = NSPasteboard.general
                pb.clearContents()
                let restored: [NSPasteboardItem] = previousItems.map { dict in
                    let item = NSPasteboardItem()
                    for (type, data) in dict {
                        item.setData(data, forType: type)
                    }
                    return item
                }
                pb.writeObjects(restored)
            }
        }
        return true
    }

    // MARK: - Media Keys (NX_KEYTYPE via NSEvent SystemDefined)

    public func sendMediaKey(_ action: MediaKeyAction) {
        let keyCode: Int32
        switch action {
        case .playPause:     keyCode = 16 // NX_KEYTYPE_PLAY
        case .nextTrack:     keyCode = 17 // NX_KEYTYPE_NEXT
        case .previousTrack: keyCode = 18 // NX_KEYTYPE_PREVIOUS
        case .volumeUp:      keyCode = 0  // NX_KEYTYPE_SOUND_UP
        case .volumeDown:    keyCode = 1  // NX_KEYTYPE_SOUND_DOWN
        case .mute:          keyCode = 7  // NX_KEYTYPE_MUTE
        }

        postMediaKey(keyCode: keyCode, down: true)
        postMediaKey(keyCode: keyCode, down: false)
    }

    private func postMediaKey(keyCode: Int32, down: Bool) {
        let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
        let data1 = Int((keyCode << 16) | ((down ? 0xA : 0xB) << 8))
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        ) else { return }
        event.cgEvent?.post(tap: .cghidEventTap)
    }

    // MARK: - Shell & App Launch

    public func runShellCommand(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", trimmed]
            try? process.run()
        }
    }

    public func launchApp(bundleIdentifier: String) {
        guard !bundleIdentifier.isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}
