import SMP4000Driver
import SwiftUI

struct DictationView: View {
    @ObservedObject var controller: SpeechMikeAirController

    var body: some View {
        let dictation = controller.dictationService
        let perms = controller.permissionManager.status

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Backend Selection Card
                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("Dictation Engine", selection: $controller.config.dictation.backend) {
                            ForEach(DictationBackend.allCases) { backend in
                                Text(backend.displayName).tag(backend)
                            }
                        }
                        .pickerStyle(.radioGroup)

                        Divider()

                        if controller.config.dictation.backend == .externalAppBridge {
                            VStack(alignment: .leading, spacing: 12) {
                                // Live Permission & App Status Row
                                HStack(spacing: 12) {
                                    PermissionChip(
                                        title: "Accessibility (Send Hotkey)",
                                        granted: perms.accessibilityGranted,
                                        actionTitle: "Grant Access",
                                        action: { controller.permissionManager.requestAccessibilityPrompt() }
                                    )

                                    if let diag = dictation.externalDiagnostic {
                                        HStack(spacing: 8) {
                                            Image(systemName: diag.isRunning ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                                .foregroundStyle(diag.isRunning ? .green : .orange)
                                            Text(diag.isRunning ? "\(diag.appName) Running" : "\(diag.appName) Not Running")
                                                .font(.caption.weight(.medium))
                                            if !diag.isRunning {
                                                Button("Launch") {
                                                    dictation.launchExternalApp(named: diag.appName)
                                                }
                                                .controlSize(.mini)
                                                .buttonStyle(.borderedProminent)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                                    }

                                    Spacer()

                                    Button("Refresh") {
                                        controller.permissionManager.refresh()
                                        dictation.rescanInstalledApps(selectedExternalName: controller.config.dictation.externalAppName)
                                    }
                                    .controlSize(.small)
                                }

                                // VoiceInk Audio Input Mode Warning (if VoiceInk ignores System Default)
                                if let routingWarning = dictation.externalDiagnostic?.audioRoutingWarning {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: "mic.badge.plus")
                                            .font(.title3)
                                            .foregroundStyle(.orange)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("External App Audio Input Override Detected")
                                                .font(.subheadline.weight(.semibold))
                                            Text(routingWarning)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9)
                                            .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                                    )
                                }

                                if !dictation.detectedExternalApps.isEmpty {
                                    Text("Detected Dictation Apps on This Mac")
                                        .font(.subheadline.weight(.semibold))

                                    HStack(spacing: 10) {
                                        ForEach(dictation.detectedExternalApps) { app in
                                            let selected = controller.config.dictation.externalAppName == app.name
                                            Button {
                                                controller.config.dictation.externalAppName = app.name
                                                dictation.refreshExternalDiagnostic(for: app.name)
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Circle()
                                                        .fill(app.isRunning ? Color.green : Color.secondary.opacity(0.4))
                                                        .frame(width: 7, height: 7)
                                                    Text(app.name)
                                                        .fontWeight(selected ? .semibold : .regular)
                                                }
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.2)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }

                                HStack(spacing: 16) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Target App Label")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        TextField("App Name", text: $controller.config.dictation.externalAppName)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 160)
                                            .onChange(of: controller.config.dictation.externalAppName) { _, newVal in
                                                dictation.refreshExternalDiagnostic(for: newVal)
                                            }
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Global Trigger Hotkey")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        KeyComboRecorderView(combo: controller.config.dictation.externalHotkey) { newCombo in
                                            controller.config.dictation.externalHotkey = newCombo
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Hotkey Dispatch Style")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Picker("", selection: $controller.config.dictation.externalHotkeyBehavior) {
                                            ForEach(ExternalHotkeyBehavior.allCases) { b in
                                                Text(b.displayName).tag(b)
                                            }
                                        }
                                        .labelsHidden()
                                        .frame(width: 230)
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Verify")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Button("Send \(controller.config.dictation.externalHotkey.displayString) Now") {
                                            dictation.sendExternalHotkeyTest(config: controller.config.dictation)
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }

                                Text("Record button uses Smart Record: hold ≥ 0.35 s for Push-to-Talk, or quick-tap to toggle recording on/off. When triggered, this driver unmutes SpeechMike, lights the Record LED red, and dispatches \(controller.config.dictation.externalHotkey.displayString) to \(controller.config.dictation.externalAppName).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            // Built-in On-Device Apple Speech (Direct SMP4000 HAL Capture)
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 16) {
                                    Picker("Recognition Locale", selection: $controller.config.dictation.appleSpeechLocaleIdentifier) {
                                        ForEach(["en_US", "en_GB", "de_DE", "fr_FR", "es_ES", "ja_JP"], id: \.self) { id in
                                            Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                                        }
                                    }
                                    .frame(width: 260)

                                    Toggle("Prefer On-Device Recognition", isOn: $controller.config.dictation.preferOnDeviceRecognition)
                                    Toggle("Auto-Paste Result to Active App", isOn: $controller.config.dictation.autoPasteAppleSpeechResult)
                                }

                                HStack(spacing: 12) {
                                    PermissionChip(
                                        title: "Microphone",
                                        granted: perms.microphoneGranted,
                                        actionTitle: "Request",
                                        action: { controller.permissionManager.requestMicrophonePermission() }
                                    )
                                    PermissionChip(
                                        title: "Speech Recognition",
                                        granted: perms.speechGranted,
                                        actionTitle: "Request",
                                        action: { controller.permissionManager.requestSpeechPermission() }
                                    )
                                    PermissionChip(
                                        title: "Accessibility (Auto-Paste)",
                                        granted: perms.accessibilityGranted,
                                        actionTitle: "Grant",
                                        action: { controller.permissionManager.requestAccessibilityPrompt() }
                                    )
                                }

                                Text("Captures audio directly from your Philips SMP4000 CoreAudio HAL endpoint (44.1 kHz) without requiring external dictation software or changing your default Mac microphone.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider()

                        HStack(spacing: 24) {
                            Toggle("Auto-switch macOS Default Mic to SMP4000 while dictating", isOn: $controller.config.dictation.autoSwitchMicToSpeechMike)
                            Toggle("Sync Record LED Red while dictating", isOn: $controller.config.dictation.syncLEDWithDictationState)
                            Toggle("Show Floating Dictation HUD", isOn: $controller.config.dictation.showFloatingHUD)
                        }
                        .font(.subheadline)
                    }
                    .padding(8)
                } label: {
                    Label("Dictation Workflow", systemImage: "waveform.badge.mic")
                        .font(.headline)
                }

                // Motion Sensor Automation Card
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Toggle("Enable Integrated Motion Sensor Automations (0x9E)", isOn: $controller.config.motionAutomation.enabled)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            StatusBadge(
                                text: "Sensor: \(controller.deviceManager.motionState.displayName)",
                                color: controller.deviceManager.motionState == .pickedUp ? .teal : .gray
                            )
                        }

                        HStack(spacing: 20) {
                            Toggle("Auto-mute mic when laid on desk", isOn: $controller.config.motionAutomation.muteMicWhenLaidDown)
                            Toggle("Auto-unmute mic when picked up", isOn: $controller.config.motionAutomation.unmuteMicWhenPickedUp)
                            Toggle("Stop active dictation on lay-down", isOn: $controller.config.motionAutomation.stopDictationWhenLaidDown)
                        }
                        .disabled(!controller.config.motionAutomation.enabled)

                        Toggle("Pulse green standby LED while resting on desk", isOn: $controller.config.motionAutomation.showLEDStatusOnDesk)
                            .disabled(!controller.config.motionAutomation.enabled)
                    }
                    .padding(8)
                } label: {
                    Label("Motion Sensor Automation", systemImage: "gyroscope")
                        .font(.headline)
                }

                // Live Test & Transcript History
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button {
                                dictation.toggleDictation(config: controller.config.dictation)
                            } label: {
                                Label(
                                    dictation.isDictating ? "Stop Dictation" : "Start Test Dictation",
                                    systemImage: dictation.isDictating ? "stop.circle.fill" : "mic.circle.fill"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(dictation.isDictating ? .red : .accentColor)

                            Text(dictation.statusLabel)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            Spacer()

                            if !dictation.history.isEmpty {
                                Button("Clear History") {
                                    dictation.clearHistory()
                                }
                                .controlSize(.small)
                            }
                        }

                        // Always-visible SMP4000 Mic Input Meter inside Dictation Studio
                        HStack(spacing: 10) {
                            Text("SMP4000 Mic")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            let level = dictation.isDictating && controller.config.dictation.backend == .appleSpeechOnDevice
                                ? dictation.liveAudioLevel
                                : controller.audioEngine.micLevel
                            if !perms.microphoneGranted {
                                Button("Grant Microphone Access for Live Meter & Built-in Speech") {
                                    controller.permissionManager.requestMicrophonePermission()
                                }
                                .controlSize(.small)
                                .buttonStyle(.bordered)
                            } else {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.secondary.opacity(0.18))
                                        Capsule()
                                            .fill(LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing))
                                            .frame(width: max(0, geo.size.width * CGFloat(level)))
                                            .animation(.linear(duration: 0.06), value: level)
                                    }
                                }
                                .frame(height: 8)

                                if controller.audioEngine.state.inputMuted {
                                    Button("Unmute") {
                                        _ = controller.audioEngine.setInputMuted(false)
                                        controller.syncStatusLEDs()
                                    }
                                    .controlSize(.mini)
                                    .buttonStyle(.borderedProminent)
                                    .tint(.orange)
                                }
                            }
                        }

                        if let err = dictation.lastError {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                        }

                        if !dictation.liveTranscript.isEmpty {
                            Text(dictation.liveTranscript)
                                .font(.body)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }

                        if dictation.history.isEmpty {
                            Text(controller.config.dictation.backend == .appleSpeechOnDevice
                                 ? "Press and hold Record (or press Command to toggle) on your SMP4000 to dictate here or into any active app."
                                 : "External dictation transcripts are handled directly by \(controller.config.dictation.externalAppName). Switch to Built-in Apple Speech above to see live transcripts here.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(dictation.history) { entry in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(entry.timestamp, format: .dateTime.hour().minute().second())
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text(entry.text)
                                        .font(.body)
                                        .textSelection(.enabled)
                                    Spacer()
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(entry.text, forType: .string)
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Copy transcript")
                                }
                                .padding(.vertical, 4)
                                Divider()
                            }
                        }
                    }
                    .padding(8)
                } label: {
                    Label("Live Dictation Console & History", systemImage: "text.bubble")
                        .font(.headline)
                }
            }
            .padding(22)
        }
        .onAppear {
            controller.permissionManager.refresh()
            controller.dictationService.rescanInstalledApps(selectedExternalName: controller.config.dictation.externalAppName)
            if controller.permissionManager.status.microphoneGranted && !controller.dictationService.isDictating {
                controller.audioEngine.startMicLevelMonitor()
            }
        }
        .onChange(of: controller.permissionManager.status.microphoneGranted) { _, granted in
            if granted && !controller.dictationService.isDictating {
                controller.audioEngine.startMicLevelMonitor()
            }
        }
        .onDisappear {
            if controller.audioEngine.isMonitoringMic {
                controller.audioEngine.stopMicLevelMonitor()
            }
        }
    }
}

struct PermissionChip: View {
    let title: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
            Text(title)
                .font(.caption.weight(.medium))
            if !granted && !actionTitle.isEmpty {
                Button(actionTitle, action: action)
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
