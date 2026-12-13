import AppKit
import SMP4000Driver
import SwiftUI

struct RemapperView: View {
    @ObservedObject var controller: SpeechMikeAirController
    var initialSelectedButton: SMP4000Button?

    @State private var selectedProfileID: UUID?
    @State private var selectedButton: SMP4000Button = .record
    @State private var showingNewProfileSheet = false
    @State private var newProfileName = ""
    @State private var newProfileBundleID = ""
    @State private var newProfileAppName = ""

    private var currentProfile: DriverProfile {
        if let id = selectedProfileID,
           let found = controller.config.profiles.first(where: { $0.id == id }) {
            return found
        }
        return controller.activeProfile
    }

    var body: some View {
        HSplitView {
            // Left Column: Profiles
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Profiles")
                        .font(.headline)
                    Spacer()
                    Button {
                        newProfileName = ""
                        newProfileBundleID = ""
                        newProfileAppName = ""
                        showingNewProfileSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Create a new Global or App-Specific Profile")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()

                List(controller.config.profiles, selection: $selectedProfileID) { profile in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(profile.name)
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            if profile.id == controller.activeProfile.id {
                                Text("ACTIVE")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.green.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.green)
                            }
                        }
                        if let appName = profile.matchedAppName, !appName.isEmpty {
                            Label("Auto when \(appName) is frontmost", systemImage: "app.badge")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(profile.id == controller.config.activeGlobalProfileID ? "Default Global Profile" : "Manual Global Profile")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(profile.id)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Auto-switch by Frontmost App", isOn: $controller.config.enablePerAppAutoSwitch)
                        .font(.caption)

                    HStack {
                        if currentProfile.matchedBundleIdentifier == nil {
                            Button("Set Active Global") {
                                controller.config.activeGlobalProfileID = currentProfile.id
                            }
                            .controlSize(.small)
                            .disabled(currentProfile.id == controller.config.activeGlobalProfileID)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            let id = currentProfile.id
                            controller.deleteProfile(id: id)
                            selectedProfileID = controller.config.profiles.first?.id
                        } label: {
                            Image(systemName: "trash")
                        }
                        .controlSize(.small)
                        .disabled(controller.config.profiles.count <= 1)
                    }
                }
                .padding(12)
            }
            .frame(minWidth: 230, maxWidth: 270)

            // Right Column: 12-Button Remapping Table & Editor
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentProfile.name)
                            .font(.title3.weight(.semibold))
                        Text("Press a physical button on the SMP4000 to locate it live, or click any row to configure its action.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !controller.permissionManager.status.accessibilityGranted {
                        Button("Grant Accessibility") {
                            controller.permissionManager.requestAccessibilityPrompt()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                    }
                }
                .padding(16)

                Divider()

                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(SMP4000Button.smp4000PhysicalButtons) { button in
                            let isPhysicallyPressed = controller.deviceManager.pressedButtons.contains(button)
                            let isSelected = selectedButton == button
                            let action = currentProfile.action(for: button)

                            ButtonRowCard(
                                button: button,
                                action: action,
                                isPhysicallyPressed: isPhysicallyPressed,
                                isSelected: isSelected,
                                onSelect: { selectedButton = button }
                            )
                        }
                    }
                    .padding(16)
                }

                Divider()

                // Bottom Action Editor Panel for Selected Button
                ButtonActionEditorView(
                    button: selectedButton,
                    action: currentProfile.action(for: selectedButton),
                    onChange: { newAction in
                        controller.updateBinding(profileID: currentProfile.id, button: selectedButton, action: newAction)
                    }
                )
                .padding(16)
                .background(.quaternary.opacity(0.35))
            }
        }
        .onAppear {
            if selectedProfileID == nil {
                selectedProfileID = controller.activeProfile.id
            }
            if let initialSelectedButton {
                selectedButton = initialSelectedButton
            }
        }
        .onChange(of: controller.deviceManager.lastButtonEvent) { _, newEdge in
            if let newEdge, newEdge.kind == .pressed {
                selectedButton = newEdge.button
            }
        }
        .sheet(isPresented: $showingNewProfileSheet) {
            NewProfileSheet(
                name: $newProfileName,
                bundleID: $newProfileBundleID,
                appName: $newProfileAppName,
                onCreate: {
                    let created = controller.addProfile(
                        name: newProfileName.isEmpty ? "Custom Profile" : newProfileName,
                        bundleIdentifier: newProfileBundleID.isEmpty ? nil : newProfileBundleID,
                        appName: newProfileAppName.isEmpty ? nil : newProfileAppName
                    )
                    selectedProfileID = created.id
                    showingNewProfileSheet = false
                },
                onCancel: { showingNewProfileSheet = false }
            )
        }
    }
}

private struct ButtonRowCard: View {
    let button: SMP4000Button
    let action: ButtonAction
    let isPhysicallyPressed: Bool
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                Image(systemName: button.symbolName)
                    .font(.system(size: 16))
                    .foregroundStyle(isPhysicallyPressed ? .red : .accentColor)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(button.displayName)
                            .font(.system(size: 13, weight: .semibold))
                        if isPhysicallyPressed {
                            Text("PRESSED")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.red, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    Text("HID Bitmask 0x\(String(format: "%04X", button.bitMask))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(action.categoryTag.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.secondary)

                Text(action.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(action == .none ? .secondary : .primary)
                    .frame(minWidth: 160, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isPhysicallyPressed ? Color.red.opacity(0.14) : (isSelected ? Color.accentColor.opacity(0.13) : Color.secondary.opacity(0.06)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isPhysicallyPressed ? Color.red : (isSelected ? Color.accentColor : Color.clear), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }
}

private enum ActionKindChoice: String, CaseIterable, Identifiable {
    case none = "Unassigned"
    case dictationPTT = "Dictation (Push-to-Talk)"
    case dictationToggle = "Dictation (Toggle)"
    case keystrokeTap = "Keyboard Shortcut (Tap)"
    case keystrokeHold = "Keyboard Shortcut (Hold)"
    case toggleMicMute = "Toggle SpeechMike Mic Mute"
    case toggleSpeakerMute = "Toggle SpeechMike Speaker Mute"
    case setDefaultMic = "Set SpeechMike as Default Mic"
    case mediaKey = "Media Control"
    case insertText = "Insert Text Macro"
    case shellCommand = "Run Shell Command"
    case launchApp = "Launch Application"
    case ledPreset = "Apply LED Preset"

    var id: String { rawValue }

    static func from(_ action: ButtonAction) -> ActionKindChoice {
        switch action {
        case .none: return .none
        case .dictationPushToTalk: return .dictationPTT
        case .dictationToggle: return .dictationToggle
        case let .keystroke(_, hold): return hold ? .keystrokeHold : .keystrokeTap
        case .toggleMicMute: return .toggleMicMute
        case .toggleSpeakerMute: return .toggleSpeakerMute
        case .setDefaultMicSpeechMike: return .setDefaultMic
        case .mediaKey: return .mediaKey
        case .insertText: return .insertText
        case .shellCommand: return .shellCommand
        case .launchApp: return .launchApp
        case .ledPreset: return .ledPreset
        }
    }
}

struct ButtonActionEditorView: View {
    let button: SMP4000Button
    let action: ButtonAction
    let onChange: (ButtonAction) -> Void

    var body: some View {
        let kind = ActionKindChoice.from(action)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Configure \(button.displayName)", systemImage: button.symbolName)
                    .font(.headline)
                Spacer()
                Picker("Action", selection: Binding(
                    get: { kind },
                    set: { newKind in
                        switch newKind {
                        case .none: onChange(.none)
                        case .dictationPTT: onChange(.dictationPushToTalk)
                        case .dictationToggle: onChange(.dictationToggle)
                        case .keystrokeTap: onChange(.keystroke(.optionSpace, holdWhilePressed: false))
                        case .keystrokeHold: onChange(.keystroke(.optionSpace, holdWhilePressed: true))
                        case .toggleMicMute: onChange(.toggleMicMute)
                        case .toggleSpeakerMute: onChange(.toggleSpeakerMute)
                        case .setDefaultMic: onChange(.setDefaultMicSpeechMike)
                        case .mediaKey: onChange(.mediaKey(.playPause))
                        case .insertText: onChange(.insertText("\n"))
                        case .shellCommand: onChange(.shellCommand("say 'SpeechMike ready'"))
                        case .launchApp: onChange(.launchApp(bundleIdentifier: "com.goodsnooze.MacWhisper", displayName: "MacWhisper"))
                        case .ledPreset: onChange(.ledPreset(.ready))
                        }
                    }
                )) {
                    ForEach(ActionKindChoice.allCases) { choice in
                        Text(choice.rawValue).tag(choice)
                    }
                }
                .frame(width: 260)
            }

            switch action {
            case let .keystroke(combo, hold):
                HStack(spacing: 12) {
                    Text("Shortcut:")
                        .font(.subheadline)
                    KeyComboRecorderView(combo: combo) { updated in
                        onChange(.keystroke(updated, holdWhilePressed: hold))
                    }
                    Toggle("Hold key down while button is held", isOn: Binding(
                        get: { hold },
                        set: { onChange(.keystroke(combo, holdWhilePressed: $0)) }
                    ))
                    .font(.caption)
                    Spacer()
                }

            case let .mediaKey(media):
                Picker("Media Key", selection: Binding(
                    get: { media },
                    set: { onChange(.mediaKey($0)) }
                )) {
                    ForEach(MediaKeyAction.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .frame(width: 260)

            case let .insertText(text):
                HStack {
                    Text("Text:")
                    TextField("Text to paste into frontmost app", text: Binding(
                        get: { text },
                        set: { onChange(.insertText($0)) }
                    ))
                    .textFieldStyle(.roundedBorder)
                }

            case let .shellCommand(cmd):
                HStack {
                    Text("zsh -lc:")
                        .font(.system(.caption, design: .monospaced))
                    TextField("Command to execute", text: Binding(
                        get: { cmd },
                        set: { onChange(.shellCommand($0)) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                }

            case let .launchApp(bundleID, appName):
                HStack {
                    TextField("App Name", text: Binding(
                        get: { appName },
                        set: { onChange(.launchApp(bundleIdentifier: bundleID, displayName: $0)) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
                    TextField("Bundle Identifier (e.g. com.apple.Notes)", text: Binding(
                        get: { bundleID },
                        set: { onChange(.launchApp(bundleIdentifier: $0, displayName: appName)) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                }

            case let .ledPreset(preset):
                Picker("LED Preset", selection: Binding(
                    get: { preset },
                    set: { onChange(.ledPreset($0)) }
                )) {
                    ForEach(SMP4000LEDPreset.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .frame(width: 260)

            default:
                Text("Ready — triggered immediately over the SMP4000 HID vendor interface.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Interactive Shortcut Key Recorder

struct KeyComboRecorderView: View {
    let combo: KeyCombo
    let onRecord: (KeyCombo) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? "Press shortcut keys… (Esc cancels)" : combo.displayString)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isRecording ? Color.red.opacity(0.18) : Color.accentColor.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isRecording ? Color.red : Color.accentColor.opacity(0.5), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53 && flags.isEmpty {
                stopRecording()
                return nil
            }
            let recorded = KeyCombo(
                keyCode: event.keyCode,
                command: flags.contains(.command),
                option: flags.contains(.option),
                control: flags.contains(.control),
                shift: flags.contains(.shift)
            )
            onRecord(recorded)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }
}

private struct NewProfileSheet: View {
    @Binding var name: String
    @Binding var bundleID: String
    @Binding var appName: String
    let onCreate: () -> Void
    let onCancel: () -> Void

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create Button Profile")
                .font(.title3.weight(.semibold))

            TextField("Profile Name (e.g. Xcode, Notes, Chrome)", text: $name)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("Optional: Bind to Specific Application")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Menu("Pick a Running App…") {
                    Button("None (Global Profile)") {
                        bundleID = ""
                        appName = ""
                    }
                    Divider()
                    ForEach(runningApps, id: \.processIdentifier) { app in
                        Button(app.localizedName ?? "App") {
                            appName = app.localizedName ?? ""
                            bundleID = app.bundleIdentifier ?? ""
                            if name.isEmpty { name = appName }
                        }
                    }
                }

                TextField("Bundle ID (leave blank for Global)", text: $bundleID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Create Profile", action: onCreate)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
