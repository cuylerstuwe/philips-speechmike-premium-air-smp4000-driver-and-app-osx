import SMP4000Driver
import SwiftUI

struct AudioLEDView: View {
    @ObservedObject var controller: SpeechMikeAirController

    var body: some View {
        let audio = controller.audioEngine
        let dm = controller.deviceManager

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // CoreAudio Mixer
                GroupBox {
                    HStack(alignment: .top, spacing: 24) {
                        // Microphone Column
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Studio Microphone (USB Input)", systemImage: audio.state.inputMuted ? "mic.slash.fill" : "mic.fill")
                                    .font(.headline)
                                Spacer()
                                if audio.state.isDefaultInput {
                                    StatusBadge(text: "System Default", color: .green)
                                }
                            }

                            if let mic = audio.state.inputEndpoint {
                                Text("\(mic.name) · \(Int(mic.sampleRate)) Hz · \(mic.channels) ch · ID \(mic.deviceID)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("SpeechMike microphone endpoint not detected.")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }

                            HStack {
                                Text("Gain")
                                    .frame(width: 48, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { Double(audio.state.inputVolume) },
                                        set: { _ = audio.setInputVolume(Float($0)) }
                                    ),
                                    in: 0...1
                                )
                                Text(String(format: "%.0f%% (%+.1f dB)", audio.state.inputVolume * 100, audio.state.inputVolumeDB))
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 108, alignment: .trailing)
                            }

                            HStack {
                                let defaultLabel = audio.state.inputUnityScalar != nil
                                    ? String(format: "Unity (0.0 dB)")
                                    : String(format: "Default (%+.1f dB · %.0f%%)", audio.state.recommendedDefaultInputDB, audio.state.recommendedDefaultInputScalar * 100)
                                Text(String(format: "Preamp range: %+.1f to %+.1f dB", audio.state.inputMinDB, audio.state.inputMaxDB))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Reset to \(defaultLabel)") {
                                    _ = audio.resetInputGainToDefault()
                                }
                                .controlSize(.mini)
                                .buttonStyle(.bordered)
                                .disabled(audio.state.inputEndpoint == nil || abs(audio.state.inputVolume - audio.state.recommendedDefaultInputScalar) < 0.005)
                            }

                            // Live RMS VU Meter
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Live Input Level")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if audio.isMonitoringMic {
                                        Text(audio.micDBFS <= -99 ? "-∞ dBFS" : String(format: "%.1f dBFS", audio.micDBFS))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(audio.micReceivingDigitalSilence ? .orange : .secondary)
                                    }
                                    if audio.state.inputMuted {
                                        Text("MUTED")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.2), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                    Spacer()
                                    if !controller.permissionManager.status.microphoneGranted {
                                        Button("Grant Mic Access") {
                                            controller.permissionManager.requestMicrophonePermission()
                                        }
                                        .controlSize(.mini)
                                        .buttonStyle(.borderedProminent)
                                    } else {
                                        Toggle("Monitor Mic VU", isOn: Binding(
                                            get: { audio.isMonitoringMic },
                                            set: { on in
                                                if on {
                                                    audio.startMicLevelMonitor()
                                                } else {
                                                    audio.stopMicLevelMonitor()
                                                }
                                            }
                                        ))
                                        .toggleStyle(.switch)
                                        .controlSize(.mini)
                                    }
                                }

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.secondary.opacity(0.18))
                                        Capsule()
                                            .fill(
                                                LinearGradient(
                                                    colors: [.green, .yellow, .red],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .frame(width: max(0, geo.size.width * CGFloat(audio.micLevel)))
                                            .animation(.linear(duration: 0.06), value: audio.micLevel)
                                    }
                                }
                                .frame(height: 10)

                                if let err = audio.lastAudioError {
                                    HStack(spacing: 8) {
                                        Text(err)
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                        if audio.micReceivingDigitalSilence {
                                            Button("Open Mic Settings") {
                                                controller.permissionManager.openSystemSettings(pane: "Privacy_Microphone")
                                            }
                                            .controlSize(.mini)
                                            .buttonStyle(.bordered)
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 10) {
                                Button(audio.state.inputMuted ? "Unmute Mic" : "Mute Mic") {
                                    _ = audio.toggleInputMute()
                                    controller.syncStatusLEDs()
                                }
                                .buttonStyle(.bordered)
                                .tint(audio.state.inputMuted ? .orange : .primary)

                                Button("Set as Default Input") {
                                    _ = audio.setSpeechMikeAsDefaultInput()
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(audio.state.inputEndpoint == nil || audio.state.isDefaultInput)
                            }
                        }
                        .frame(maxWidth: .infinity)

                        Divider()

                        // Speaker Column
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Built-in Speaker (USB Output)", systemImage: audio.state.outputMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.headline)
                                Spacer()
                                if audio.state.isDefaultOutput {
                                    StatusBadge(text: "System Default", color: .blue)
                                }
                            }

                            if let spk = audio.state.outputEndpoint {
                                Text("\(spk.name) · \(Int(spk.sampleRate)) Hz · \(spk.channels) ch · ID \(spk.deviceID)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("SpeechMike speaker endpoint not detected.")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }

                            HStack {
                                Text("Volume")
                                    .frame(width: 48, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { Double(audio.state.outputVolume) },
                                        set: { _ = audio.setOutputVolume(Float($0)) }
                                    ),
                                    in: 0...1
                                )
                                Text(String(format: "%.0f%% (%+.1f dB)", audio.state.outputVolume * 100, audio.state.outputVolumeDB))
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 108, alignment: .trailing)
                            }

                            HStack {
                                Text(String(format: "Range: %+.1f to %+.1f dB", audio.state.outputMinDB, audio.state.outputMaxDB))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if let unity = audio.state.outputUnityScalar {
                                    Button(String(format: "Unity (0.0 dB · %.0f%%)", unity * 100)) {
                                        _ = audio.resetOutputVolumeToUnity()
                                    }
                                    .controlSize(.mini)
                                    .buttonStyle(.bordered)
                                    .disabled(audio.state.outputEndpoint == nil || abs(audio.state.outputVolume - unity) < 0.005)
                                }
                            }

                            Spacer(minLength: 16)

                            HStack(spacing: 10) {
                                Button(audio.state.outputMuted ? "Unmute Speaker" : "Mute Speaker") {
                                    _ = audio.toggleOutputMute()
                                }
                                .buttonStyle(.bordered)

                                Button("Play Test Chime") {
                                    audio.playSpeakerTestChime()
                                }
                                .buttonStyle(.bordered)
                                .disabled(audio.state.outputEndpoint == nil || audio.isPlayingTestTone)

                                Button("Set Default Output") {
                                    _ = audio.setSpeechMikeAsDefaultOutput()
                                }
                                .buttonStyle(.bordered)
                                .disabled(audio.state.outputEndpoint == nil || audio.state.isDefaultOutput)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(10)
                } label: {
                    Label("CoreAudio USB Mixer", systemImage: "hifispeaker.2")
                        .font(.headline)
                }

                // 10-Channel Hardware LED Matrix
                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Presets")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Toggle("Auto-Sync LED with Mic Mute", isOn: $controller.config.syncLEDWithMicMute)
                                .font(.caption)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
                            ForEach(SMP4000LEDPreset.allCases) { preset in
                                Button(preset.displayName) {
                                    dm.applyLEDPreset(preset)
                                }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                                .disabled(!dm.isConnected)
                            }
                        }

                        Divider()

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], spacing: 12) {
                            ForEach(SMP4000LED.allCases) { led in
                                HStack {
                                    Text(led.displayName)
                                        .font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Picker("", selection: Binding(
                                        get: { dm.ledState[led] },
                                        set: { dm.setLED(led, mode: $0) }
                                    )) {
                                        ForEach(SMP4000LEDMode.allCases) { mode in
                                            Text(mode.displayName).tag(mode)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    .frame(width: 205)
                                    .disabled(!dm.isConnected)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }

                        HStack {
                            Text("Encoded 0x02 Output Report:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(dm.ledState.encodeReport().map { String(format: "%02X", $0) }.joined(separator: " "))
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    .padding(10)
                } label: {
                    Label("10-Channel Hardware LED Matrix (Opcode 0x02)", systemImage: "lightbulb.led.fill")
                        .font(.headline)
                }
            }
            .padding(22)
        }
        .onAppear {
            controller.permissionManager.refresh()
            if controller.permissionManager.status.microphoneGranted && !controller.dictationService.isDictating {
                audio.startMicLevelMonitor()
            }
        }
        .onChange(of: controller.permissionManager.status.microphoneGranted) { _, granted in
            if granted && !controller.dictationService.isDictating {
                audio.startMicLevelMonitor()
            }
        }
        .onDisappear {
            if audio.isMonitoringMic {
                audio.stopMicLevelMonitor()
            }
        }
    }
}
