import SMP4000Driver
import SwiftUI

struct OverviewView: View {
    @ObservedObject var controller: SpeechMikeAirController
    let onSelectButtonToRemap: (SMP4000Button) -> Void

    var body: some View {
        let dm = controller.deviceManager
        let audio = controller.audioEngine

        ScrollView {
            HStack(alignment: .top, spacing: 24) {
                // Left: Interactive Physical SMP4000 Hardware Diagram
                VStack(spacing: 12) {
                    SMP4000HardwareDiagramView(
                        pressedButtons: dm.pressedButtons,
                        ledState: dm.ledState,
                        activeProfile: controller.activeProfile,
                        isConnected: dm.isConnected,
                        onButtonTap: onSelectButtonToRemap,
                        onLEDTap: { led in
                            let nextRaw = (dm.ledState[led].rawValue + 1) % 4
                            if let nextMode = SMP4000LEDMode(rawValue: nextRaw) {
                                dm.setLED(led, mode: nextMode)
                            }
                        }
                    )

                    Text("Press physical buttons to test · Click any button to remap · Click LEDs to cycle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(width: 310)

                // Right: Live Telemetry, Status & Activity Dashboard
                VStack(alignment: .leading, spacing: 16) {
                    // Connection & Identity Hero Card
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(dm.identity?.model.displayName ?? "Philips SMP4000 SpeechMike Premium Air")
                                        .font(.title3.weight(.semibold))
                                    HStack(spacing: 10) {
                                        StatusBadge(
                                            text: dm.isConnected ? "HID Connected" : "Disconnected",
                                            color: dm.isConnected ? .green : .orange
                                        )
                                        StatusBadge(
                                            text: dm.eventMode.displayName,
                                            color: dm.eventMode == .hid ? .blue : .purple
                                        )
                                        if dm.motionState != .unknown {
                                            StatusBadge(
                                                text: dm.motionState == .pickedUp ? "In Hand" : "On Desk",
                                                color: dm.motionState == .pickedUp ? .teal : .gray
                                            )
                                        }
                                    }
                                }
                                Spacer()
                                if dm.isConnected && dm.eventMode != .hid {
                                    Button("Switch to HID Mode") {
                                        Task { await dm.setEventMode(.hid) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                } else if !dm.isConnected {
                                    Button(controller.isRecoveringUSB ? "Recovering…" : "Recover USB") {
                                        controller.recoverUSBConnection()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(controller.isRecoveringUSB)
                                }
                            }

                            Divider()

                            LazyVGrid(columns: [
                                GridItem(.flexible()),
                                GridItem(.flexible()),
                                GridItem(.flexible()),
                            ], alignment: .leading, spacing: 12) {
                                MetricTile(title: "Serial Number", value: dm.identity?.serialNumber.map { "#\($0)" } ?? "—")
                                MetricTile(title: "Firmware", value: dm.identity?.firmware?.summary ?? "—")
                                MetricTile(title: "USB VID / PID", value: dm.identity.map { String(format: "%04X:%04X", $0.vendorID, $0.productID) } ?? "0911:0C1D")
                                MetricTile(title: "Sensor (0x9F)", value: dm.identity?.sensorTelemetryHex ?? "—")
                                MetricTile(title: "Active Profile", value: controller.activeProfile.name)
                                MetricTile(title: "Wireless 0x94", value: dm.wirelessStatus?.hexSummary ?? "Standby / Listening")
                            }
                        }
                        .padding(6)
                    } label: {
                        Label("Hardware Identity & Telemetry", systemImage: "cpu")
                            .font(.headline)
                    }

                    // Quick Controls Row
                    HStack(spacing: 14) {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Button {
                                        controller.dictationService.toggleDictation(config: controller.config.dictation)
                                    } label: {
                                        Label(
                                            controller.dictationService.isDictating ? "Stop Dictation" : "Test Dictation",
                                            systemImage: controller.dictationService.isDictating ? "stop.circle.fill" : "record.circle"
                                        )
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(controller.dictationService.isDictating ? .red : .accentColor)

                                    Button {
                                        _ = audio.toggleInputMute()
                                        controller.syncStatusLEDs()
                                    } label: {
                                        Label(
                                            audio.state.inputMuted ? "Unmute Mic" : "Mute Mic",
                                            systemImage: audio.state.inputMuted ? "mic.slash.fill" : "mic.fill"
                                        )
                                    }
                                    .buttonStyle(.bordered)
                                }

                                HStack(spacing: 8) {
                                    Text("Quick LED:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    ForEach([SMP4000LEDPreset.off, .ready, .recordOverwrite, .standbyOverwrite], id: \.self) { preset in
                                        Button(preset.displayName.components(separatedBy: " ").first ?? preset.rawValue) {
                                            dm.applyLEDPreset(preset)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(!dm.isConnected)
                                    }
                                }
                            }
                            .padding(6)
                        } label: {
                            Label("Quick Hardware Actions", systemImage: "bolt.fill")
                                .font(.headline)
                        }
                    }

                    // Audio Snapshot Card
                    GroupBox {
                        HStack(spacing: 20) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label("Microphone", systemImage: audio.state.inputMuted ? "mic.slash.fill" : "mic.fill")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    if audio.state.isDefaultInput {
                                        StatusBadge(text: "Default Input", color: .green)
                                    } else {
                                        Button("Use as Default") {
                                            _ = audio.setSpeechMikeAsDefaultInput()
                                        }
                                        .controlSize(.small)
                                    }
                                }
                                Slider(
                                    value: Binding(
                                        get: { Double(audio.state.inputVolume) },
                                        set: { _ = audio.setInputVolume(Float($0)) }
                                    ),
                                    in: 0...1
                                )
                                HStack {
                                    Text(audio.state.inputEndpoint.map { String(format: "%d Hz · %.0f%% (%+.1f dB)", Int($0.sampleRate), audio.state.inputVolume * 100, audio.state.inputVolumeDB) } ?? "USB Mic Not Found")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Reset Default") {
                                        _ = audio.resetInputGainToDefault()
                                    }
                                    .controlSize(.mini)
                                    .buttonStyle(.bordered)
                                    .disabled(audio.state.inputEndpoint == nil || abs(audio.state.inputVolume - audio.state.recommendedDefaultInputScalar) < 0.005)
                                }
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label("Built-in Speaker", systemImage: audio.state.outputMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Button("Test Chime") {
                                        audio.playSpeakerTestChime()
                                    }
                                    .controlSize(.small)
                                    .disabled(audio.state.outputEndpoint == nil || audio.isPlayingTestTone)
                                }
                                Slider(
                                    value: Binding(
                                        get: { Double(audio.state.outputVolume) },
                                        set: { _ = audio.setOutputVolume(Float($0)) }
                                    ),
                                    in: 0...1
                                )
                                HStack {
                                    Text(audio.state.outputEndpoint.map { String(format: "%d Hz · %.0f%% (%+.1f dB)%@", Int($0.sampleRate), audio.state.outputVolume * 100, audio.state.outputVolumeDB, audio.state.outputMuted ? " (Muted)" : "") } ?? "USB Speaker Not Found")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if let unity = audio.state.outputUnityScalar {
                                        Button("Unity 0 dB") {
                                            _ = audio.resetOutputVolumeToUnity()
                                        }
                                        .controlSize(.mini)
                                        .buttonStyle(.bordered)
                                        .disabled(audio.state.outputEndpoint == nil || abs(audio.state.outputVolume - unity) < 0.005)
                                    }
                                }
                            }
                        }
                        .padding(6)
                    } label: {
                        Label("USB Audio Subsystem", systemImage: "hifispeaker.2")
                            .font(.headline)
                    }

                    // Permissions Warning (if Accessibility missing)
                    if !controller.permissionManager.status.accessibilityGranted {
                        GroupBox {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.shield.fill")
                                    .font(.title2)
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Accessibility Permission Recommended")
                                        .font(.subheadline.weight(.semibold))
                                    Text("HID button reading works now without permissions, but dispatching global shortcuts & pasting dictation into other apps requires Accessibility access.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Grant Access") {
                                    controller.permissionManager.requestAccessibilityPrompt()
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(4)
                        }
                    }

                    // Live Activity Feed
                    GroupBox {
                        if controller.activityLog.isEmpty {
                            Text("Waiting for SMP4000 events… Press any button or lift the microphone.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                        } else {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(controller.activityLog.prefix(8)) { item in
                                    HStack(spacing: 8) {
                                        Text(item.timestamp, format: .dateTime.hour().minute().second())
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Text(item.category.uppercased())
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(.quaternary, in: Capsule())
                                        Text(item.message)
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                }
                            }
                            .padding(4)
                        }
                    } label: {
                        Label("Live Driver Activity", systemImage: "list.bullet.rectangle")
                            .font(.headline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(22)
        }
    }
}

// MARK: - Interactive Physical SMP4000 Silhouette Diagram

struct SMP4000HardwareDiagramView: View {
    let pressedButtons: Set<SMP4000Button>
    let ledState: SMP4000LEDState
    let activeProfile: DriverProfile
    let isConnected: Bool
    let onButtonTap: (SMP4000Button) -> Void
    let onLEDTap: (SMP4000LED) -> Void

    @State private var blinkPhaseSlow = true
    @State private var blinkPhaseFast = true

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // Main Handheld Body
            ZStack {
                // Sculpted SpeechMike Premium Air Chassis
                RoundedRectangle(cornerRadius: 42, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.22, green: 0.23, blue: 0.25),
                                Color(red: 0.14, green: 0.15, blue: 0.17),
                                Color(red: 0.10, green: 0.11, blue: 0.13),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 224, height: 530)
                    .overlay(
                        RoundedRectangle(cornerRadius: 42, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.5
                            )
                    )
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 8)

                VStack(spacing: 11) {
                    // Microphone Grille + Top Status LED Bar
                    VStack(spacing: 7) {
                        Capsule()
                            .fill(Color.black.opacity(0.55))
                            .frame(width: 110, height: 42)
                            .overlay(
                                VStack(spacing: 4) {
                                    ForEach(0..<4, id: \.self) { _ in
                                        HStack(spacing: 6) {
                                            ForEach(0..<10, id: \.self) { _ in
                                                Circle().fill(Color.white.opacity(0.14)).frame(width: 3, height: 3)
                                            }
                                        }
                                    }
                                }
                            )

                        // Interactive Dual-Color Record & Instruction LEDs
                        HStack(spacing: 18) {
                            LEDIndicatorDot(
                                label: "REC",
                                greenMode: ledState[.recordGreen],
                                redMode: ledState[.recordRed],
                                slowOn: blinkPhaseSlow,
                                fastOn: blinkPhaseFast,
                                onTap: { onLEDTap(.recordRed) }
                            )
                            LEDIndicatorDot(
                                label: "INSTR",
                                greenMode: ledState[.instructionGreen],
                                redMode: ledState[.instructionRed],
                                slowOn: blinkPhaseSlow,
                                fastOn: blinkPhaseFast,
                                onTap: { onLEDTap(.instructionGreen) }
                            )
                            LEDIndicatorDot(
                                label: "AIR",
                                greenMode: isConnected ? .on : .off,
                                redMode: isConnected ? .off : .blinkSlow,
                                slowOn: blinkPhaseSlow,
                                fastOn: blinkPhaseFast,
                                onTap: {}
                            )
                        }
                    }
                    .padding(.top, 14)

                    // Row 1: EoL/Prio & Instruction
                    HStack(spacing: 12) {
                        DiagramButton(
                            button: .eolPrio,
                            width: 78,
                            height: 30,
                            isPressed: pressedButtons.contains(.eolPrio),
                            tooltip: activeProfile.action(for: .eolPrio).displayName,
                            onTap: { onButtonTap(.eolPrio) }
                        )
                        DiagramButton(
                            button: .instruction,
                            width: 78,
                            height: 30,
                            isPressed: pressedButtons.contains(.instruction),
                            tooltip: activeProfile.action(for: .instruction).displayName,
                            onTap: { onButtonTap(.instruction) }
                        )
                    }

                    // Row 2: Ins/Ovr with embedded dual-color LED
                    ZStack(alignment: .trailing) {
                        DiagramButton(
                            button: .insertOverwrite,
                            width: 168,
                            height: 30,
                            isPressed: pressedButtons.contains(.insertOverwrite),
                            tooltip: activeProfile.action(for: .insertOverwrite).displayName,
                            onTap: { onButtonTap(.insertOverwrite) }
                        )
                        LEDIndicatorDot(
                            label: nil,
                            greenMode: ledState[.insertOverwriteGreen],
                            redMode: ledState[.insertOverwriteRed],
                            slowOn: blinkPhaseSlow,
                            fastOn: blinkPhaseFast,
                            onTap: { onLEDTap(.insertOverwriteRed) }
                        )
                        .padding(.trailing, 10)
                    }

                    // Row 3: Central Record Hero Button
                    DiagramButton(
                        button: .record,
                        width: 76,
                        height: 52,
                        cornerRadius: 26,
                        accentColor: .red,
                        isPressed: pressedButtons.contains(.record),
                        tooltip: activeProfile.action(for: .record).displayName,
                        onTap: { onButtonTap(.record) }
                    )

                    // Row 4: Transport Row (REW / PLAY / FF)
                    HStack(spacing: 8) {
                        DiagramButton(
                            button: .rewind,
                            width: 52,
                            height: 36,
                            isPressed: pressedButtons.contains(.rewind),
                            tooltip: activeProfile.action(for: .rewind).displayName,
                            onTap: { onButtonTap(.rewind) }
                        )
                        DiagramButton(
                            button: .play,
                            width: 56,
                            height: 40,
                            accentColor: .blue,
                            isPressed: pressedButtons.contains(.play),
                            tooltip: activeProfile.action(for: .play).displayName,
                            onTap: { onButtonTap(.play) }
                        )
                        DiagramButton(
                            button: .fastForward,
                            width: 52,
                            height: 36,
                            isPressed: pressedButtons.contains(.fastForward),
                            tooltip: activeProfile.action(for: .fastForward).displayName,
                            onTap: { onButtonTap(.fastForward) }
                        )
                    }

                    // Touch Navigation Pad + Mouse Buttons
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.black.opacity(0.42))
                            .frame(width: 74, height: 48)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                            )
                            .overlay(
                                VStack(spacing: 2) {
                                    Image(systemName: "hand.point.up.left.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.white.opacity(0.45))
                                    Text("TOUCH")
                                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.4))
                                }
                            )
                    }

                    // Programmable Function Keys F1-F4 with Individual LEDs
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            FunctionDiagramButton(
                                button: .f1,
                                ledMode: ledState[.f1],
                                slowOn: blinkPhaseSlow,
                                fastOn: blinkPhaseFast,
                                isPressed: pressedButtons.contains(.f1),
                                tooltip: activeProfile.action(for: .f1).displayName,
                                onTap: { onButtonTap(.f1) },
                                onLEDTap: { onLEDTap(.f1) }
                            )
                            FunctionDiagramButton(
                                button: .f2,
                                ledMode: ledState[.f2],
                                slowOn: blinkPhaseSlow,
                                fastOn: blinkPhaseFast,
                                isPressed: pressedButtons.contains(.f2),
                                tooltip: activeProfile.action(for: .f2).displayName,
                                onTap: { onButtonTap(.f2) },
                                onLEDTap: { onLEDTap(.f2) }
                            )
                        }
                        HStack(spacing: 12) {
                            FunctionDiagramButton(
                                button: .f3,
                                ledMode: ledState[.f3],
                                slowOn: blinkPhaseSlow,
                                fastOn: blinkPhaseFast,
                                isPressed: pressedButtons.contains(.f3),
                                tooltip: activeProfile.action(for: .f3).displayName,
                                onTap: { onButtonTap(.f3) },
                                onLEDTap: { onLEDTap(.f3) }
                            )
                            FunctionDiagramButton(
                                button: .f4,
                                ledMode: ledState[.f4],
                                slowOn: blinkPhaseSlow,
                                fastOn: blinkPhaseFast,
                                isPressed: pressedButtons.contains(.f4),
                                tooltip: activeProfile.action(for: .f4).displayName,
                                onTap: { onButtonTap(.f4) },
                                onLEDTap: { onLEDTap(.f4) }
                            )
                        }
                    }

                    // Bottom Speaker Grille
                    HStack(spacing: 4) {
                        ForEach(0..<12, id: \.self) { _ in
                            Capsule()
                                .fill(Color.white.opacity(0.12))
                                .frame(width: 5, height: 18)
                        }
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 12)
                }
            }

            // Rear Command Trigger Sidebar Indicator
            VStack(spacing: 8) {
                Text("REAR")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                DiagramButton(
                    button: .command,
                    width: 48,
                    height: 86,
                    cornerRadius: 14,
                    accentColor: .purple,
                    isPressed: pressedButtons.contains(.command),
                    tooltip: activeProfile.action(for: .command).displayName,
                    onTap: { onButtonTap(.command) }
                )
            }
        }
        .task {
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 220_000_000)
                tick += 1
                blinkPhaseFast.toggle()
                if tick % 2 == 0 {
                    blinkPhaseSlow.toggle()
                }
            }
        }
    }
}

private struct DiagramButton: View {
    let button: SMP4000Button
    let width: CGFloat
    let height: CGFloat
    var cornerRadius: CGFloat = 9
    var accentColor: Color = .cyan
    let isPressed: Bool
    let tooltip: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isPressed ? accentColor : Color.white.opacity(0.11))
                .frame(width: width, height: height)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(isPressed ? Color.white.opacity(0.85) : Color.white.opacity(0.18), lineWidth: isPressed ? 2 : 1)
                )
                .overlay(
                    Text(button.shortLabel)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(isPressed ? .white : .white.opacity(0.88))
                )
                .shadow(color: isPressed ? accentColor.opacity(0.75) : .clear, radius: 8)
                .scaleEffect(isPressed ? 0.94 : 1.0)
                .animation(.easeOut(duration: 0.08), value: isPressed)
        }
        .buttonStyle(.plain)
        .help("\(button.displayName) → \(tooltip)")
    }
}

private struct FunctionDiagramButton: View {
    let button: SMP4000Button
    let ledMode: SMP4000LEDMode
    let slowOn: Bool
    let fastOn: Bool
    let isPressed: Bool
    let tooltip: String
    let onTap: () -> Void
    let onLEDTap: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            DiagramButton(
                button: button,
                width: 78,
                height: 30,
                accentColor: .orange,
                isPressed: isPressed,
                tooltip: tooltip,
                onTap: onTap
            )
            LEDIndicatorDot(
                label: nil,
                greenMode: .off,
                redMode: ledMode,
                singleColor: .orange,
                slowOn: slowOn,
                fastOn: fastOn,
                onTap: onLEDTap
            )
            .padding(4)
        }
    }
}

private struct LEDIndicatorDot: View {
    let label: String?
    let greenMode: SMP4000LEDMode
    let redMode: SMP4000LEDMode
    var singleColor: Color? = nil
    let slowOn: Bool
    let fastOn: Bool
    let onTap: () -> Void

    private func active(_ mode: SMP4000LEDMode) -> Bool {
        switch mode {
        case .off: return false
        case .on: return true
        case .blinkSlow: return slowOn
        case .blinkFast: return fastOn
        }
    }

    var body: some View {
        let g = active(greenMode)
        let r = active(redMode)
        let litColor: Color = {
            if let singleColor {
                return r ? singleColor : Color.white.opacity(0.16)
            }
            if g && r { return .orange }
            if r { return .red }
            if g { return .green }
            return Color.white.opacity(0.16)
        }()
        let isLit = g || r

        Button(action: onTap) {
            HStack(spacing: 4) {
                Circle()
                    .fill(litColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: isLit ? litColor.opacity(0.85) : .clear, radius: 5)
                if let label {
                    Text(label)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }
}

struct MetricTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
