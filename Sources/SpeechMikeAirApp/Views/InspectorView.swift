import AppKit
import SMP4000Driver
import SwiftUI

struct InspectorView: View {
    @ObservedObject var controller: SpeechMikeAirController
    @State private var rawHexInput: String = "86"
    @State private var rawStatusMessage: String = ""
    @State private var filterText: String = ""
    @State private var isQueryingRegisters: Bool = false

    private var filteredPackets: [SMP4000PacketRecord] {
        let all = controller.deviceManager.packetLog.reversed()
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(all) }
        return all.filter {
            $0.hexString.lowercased().contains(q) ||
            $0.decodedSummary.lowercased().contains(q) ||
            $0.direction.rawValue.lowercased().contains(q)
        }
    }

    var body: some View {
        let dm = controller.deviceManager
        let perms = controller.permissionManager.status

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Hardware Mode & Driver Settings
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 16) {
                            Picker("Hardware Event Mode (0x8D / 0x0D)", selection: Binding(
                                get: { dm.eventMode },
                                set: { mode in Task { await dm.setEventMode(mode) } }
                            )) {
                                ForEach(SMP4000EventMode.allCases) { mode in
                                    Text("\(mode.displayName) (0x\(String(format: "%02X", mode.rawValue)))").tag(mode)
                                }
                            }
                            .frame(width: 420)
                            .disabled(!dm.isConnected)

                            Button("Refresh") {
                                Task { await dm.refreshEventMode() }
                            }
                            .disabled(!dm.isConnected)
                        }

                        Text(dm.eventMode.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack(spacing: 24) {
                            Toggle("Auto-switch to HID Event Mode (0x00) on connect", isOn: $controller.config.autoSwitchToHIDMode)
                            Toggle("Restore original Event Mode (\(dm.originalEventModeOnConnect?.displayName ?? "Keyboard")) on quit", isOn: $controller.config.restoreEventModeOnQuit)
                        }
                        .font(.subheadline)

                        Divider()

                        HStack(spacing: 12) {
                            PermissionChip(title: "Vendor HID 0xFFA0", granted: perms.hidVendorAccess, actionTitle: "", action: {})
                            PermissionChip(title: "Accessibility", granted: perms.accessibilityGranted, actionTitle: "Grant") {
                                controller.permissionManager.requestAccessibilityPrompt()
                            }
                            PermissionChip(title: "Microphone", granted: perms.microphoneGranted, actionTitle: "Grant") {
                                controller.permissionManager.requestMicrophonePermission()
                            }
                            PermissionChip(title: "Speech Recognition", granted: perms.speechGranted, actionTitle: "Grant") {
                                controller.permissionManager.requestSpeechPermission()
                            }
                            Spacer()
                            Button("Refresh Status") {
                                controller.permissionManager.refresh()
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(8)
                } label: {
                    Label("Hardware Event Mode & Driver Lifecycle", systemImage: "gearshape.2")
                        .font(.headline)
                }

                // USB Topology & Software Recovery
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            let topo = dm.usbTopology ?? controller.config.lastUSBTopology
                            VStack(alignment: .leading, spacing: 2) {
                                if let topo {
                                    Text("\(topo.parentHubName) (\(topo.hubLocationHex)) · Port \(topo.portNumber)")
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    Text("Hub VID:PID 0x\(String(format: "%04X", topo.parentHubVendorID)):0x\(String(format: "%04X", topo.parentHubProductID)) · Per-Port Power Descriptor: \(topo.supportsPerPortPower ? "Yes" : "No")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("No USB hub topology cached yet — connect the SMP4000 once to record its hub & port.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button {
                                controller.recoverUSBConnection()
                            } label: {
                                Label(controller.isRecoveringUSB ? "Recovering…" : "Recover USB Connection", systemImage: "arrow.clockwise.circle")
                            }
                            .buttonStyle(.bordered)
                            .disabled(controller.isRecoveringUSB)
                        }

                        if let rec = controller.lastRecoveryResult {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(rec.steps, id: \.self) { step in
                                    Text("• \(step)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                if let advice = rec.recommendation {
                                    Text(advice)
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                        .padding(.top, 2)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(8)
                } label: {
                    Label("USB Topology & Software Recovery", systemImage: "cable.connector")
                        .font(.headline)
                }

                // Hardware Register Snapshot
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Query all known read-only Philips HID telemetry registers (0x81–0x9F).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                isQueryingRegisters = true
                                Task {
                                    await dm.queryRegisterSnapshot()
                                    isQueryingRegisters = false
                                }
                            } label: {
                                Label(isQueryingRegisters ? "Querying…" : "Read Hardware Registers", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!dm.isConnected || isQueryingRegisters)
                        }

                        if dm.registerSnapshot.isEmpty {
                            Text("Click \"Read Hardware Registers\" to snapshot the connected SMP4000.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 4)
                        } else {
                            VStack(spacing: 4) {
                                ForEach(dm.registerSnapshot) { entry in
                                    HStack(spacing: 12) {
                                        Text(String(format: "0x%02X", entry.opcode))
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.blue)
                                            .frame(width: 40, alignment: .leading)
                                        Text(entry.name)
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .frame(width: 130, alignment: .leading)
                                        Text(entry.hexString)
                                            .font(.system(size: 11, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(width: 210, alignment: .leading)
                                        Text(entry.decoded)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                            .padding(8)
                            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(8)
                } label: {
                    Label("Hardware Register Snapshot", systemImage: "memorychip")
                        .font(.headline)
                }

                // Raw 9-Byte Report Console
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            TextField("Hex bytes (e.g. 86 or 91 or 02 00 00 00 00 00 03 00 00)", text: $rawHexInput)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))

                            Button("Send 9-Byte Report") {
                                sendRawHex()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!dm.isConnected)
                        }

                        HStack(spacing: 8) {
                            Text("Quick probes:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach([
                                ("Serial (86)", "86"),
                                ("Device Code (8B)", "8B"),
                                ("Event Mode (8D)", "8D"),
                                ("Firmware (91)", "91"),
                                ("Sensor (9F)", "9F"),
                                ("Rec Green LED", "02 00 00 00 00 00 03 00 00"),
                                ("LEDs Off", "02 00 00 00 00 00 00 00 00"),
                            ], id: \.0) { label, hex in
                                Button(label) {
                                    rawHexInput = hex
                                    sendRawHex()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!dm.isConnected)
                            }
                        }

                        if !rawStatusMessage.isEmpty {
                            Text(rawStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                } label: {
                    Label("Raw HID Opcode Lab (Report ID 0 · 9 Bytes)", systemImage: "terminal")
                        .font(.headline)
                }

                // Live Packet Stream
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            TextField("Filter hex or decoded event…", text: $filterText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 240)

                            Spacer()

                            Toggle("Pause Stream", isOn: Binding(
                                get: { dm.isPacketLogPaused },
                                set: { dm.isPacketLogPaused = $0 }
                            ))
                                .toggleStyle(.switch)
                                .controlSize(.small)

                            Button("Copy Log") {
                                let lines = filteredPackets.map {
                                    "\($0.direction.rawValue) \($0.hexString) | \($0.decodedSummary)"
                                }.joined(separator: "\n")
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(lines, forType: .string)
                            }
                            .controlSize(.small)

                            Button("Clear") {
                                dm.clearPacketLog()
                            }
                            .controlSize(.small)
                        }

                        VStack(spacing: 0) {
                            if filteredPackets.isEmpty {
                                Text("No HID packets captured yet.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(14)
                            } else {
                                ForEach(filteredPackets.prefix(80)) { pkt in
                                    HStack(spacing: 10) {
                                        Text(pkt.timestamp, format: .dateTime.hour().minute().second().secondFraction(.fractional(3)))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 82, alignment: .leading)

                                        Text(pkt.direction.rawValue)
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(pkt.direction == .incoming ? Color.green.opacity(0.2) : Color.blue.opacity(0.2), in: Capsule())
                                            .foregroundStyle(pkt.direction == .incoming ? .green : .blue)
                                            .frame(width: 38)

                                        Text(pkt.hexString)
                                            .font(.system(size: 11, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(width: 215, alignment: .leading)

                                        Text(pkt.decodedSummary)
                                            .font(.system(size: 11))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    Divider()
                                }
                            }
                        }
                        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(8)
                } label: {
                    Label("Live HID Packet Stream (\(dm.packetLog.count))", systemImage: "waveform.path.ecg")
                        .font(.headline)
                }
            }
            .padding(22)
        }
    }

    private func sendRawHex() {
        let tokens = rawHexInput
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
        var bytes: [UInt8] = []
        for tok in tokens {
            let s = tok.hasPrefix("0x") || tok.hasPrefix("0X") ? String(tok.dropFirst(2)) : String(tok)
            guard let val = UInt8(s, radix: 16) else {
                rawStatusMessage = "Invalid hex token: '\(tok)'"
                return
            }
            bytes.append(val)
        }
        guard !bytes.isEmpty, bytes.count <= 9 else {
            rawStatusMessage = "Provide between 1 and 9 hex bytes."
            return
        }
        do {
            let sent = try controller.deviceManager.sendRawReport(bytes)
            rawStatusMessage = "Sent: \(sent.map { String(format: "%02X", $0) }.joined(separator: " "))"
        } catch {
            rawStatusMessage = "Send error: \(error.localizedDescription)"
        }
    }
}
