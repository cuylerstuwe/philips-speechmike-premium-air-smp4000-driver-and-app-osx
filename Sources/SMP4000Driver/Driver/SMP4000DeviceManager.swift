import Foundation

public struct SMP4000ButtonEdgeEvent: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case pressed
        case released
    }
    public let button: SMP4000Button
    public let kind: Kind
    public let allPressed: Set<SMP4000Button>
    public let timestamp: Date
}

public struct SMP4000RegisterSnapshotEntry: Identifiable, Equatable, Sendable {
    public var id: UInt8 { opcode }
    public let opcode: UInt8
    public let name: String
    public let bytes: [UInt8]
    public let decoded: String

    public var hexString: String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

/// High-level reactive driver controller for the Philips SMP4000 SpeechMike Premium Air.
@MainActor
public final class SMP4000DeviceManager: ObservableObject {
    @Published public private(set) var isConnected: Bool = false
    @Published public private(set) var identity: SMP4000DeviceIdentity?
    @Published public private(set) var eventMode: SMP4000EventMode = .keyboard
    @Published public private(set) var originalEventModeOnConnect: SMP4000EventMode?
    @Published public private(set) var pressedButtons: Set<SMP4000Button> = []
    @Published public private(set) var lastButtonEvent: SMP4000ButtonEdgeEvent?
    @Published public private(set) var motionState: SMP4000MotionState = .unknown
    @Published public private(set) var wirelessStatus: SMP4000WirelessStatus?
    @Published public private(set) var ledState: SMP4000LEDState = SMP4000LEDState()
    @Published public private(set) var packetLog: [SMP4000PacketRecord] = []
    @Published public private(set) var registerSnapshot: [SMP4000RegisterSnapshotEntry] = []
    @Published public private(set) var usbTopology: SMP4000USBTopologyRecord?
    @Published public private(set) var lastError: String?
    @Published public var isPacketLogPaused: Bool = false

    /// Whether to automatically switch the SMP4000 into HID Event Mode (0x00) upon connection.
    public var autoSwitchToHIDMode: Bool = true
    /// Whether to restore the device's original Event Mode (e.g., Keyboard Mode) when quitting manually.
    /// Never applied during macOS power-off/restart to avoid mid-shutdown non-volatile mode writes.
    public var restoreEventModeOnShutdown: Bool = false

    public var onButtonEdge: ((SMP4000ButtonEdgeEvent) -> Void)?
    public var onMotionChange: ((SMP4000MotionState) -> Void)?
    public var onWirelessStatus: ((SMP4000WirelessStatus) -> Void)?
    public var onTopologyDetected: ((SMP4000USBTopologyRecord) -> Void)?

    public let transport: SMP4000HIDTransport
    private let maxPacketLogCount = 400
    private var handshakeTask: Task<Void, Never>?
    private var baseLEDState = SMP4000LEDState()
    private var overrideLEDState: SMP4000LEDState?

    public init(transport: SMP4000HIDTransport = SMP4000HIDTransport()) {
        self.transport = transport
        self.transport.delegate = self
    }

    public func start() {
        do {
            try transport.start()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func shutdown(isSystemPowerOff: Bool = false) {
        handshakeTask?.cancel()
        handshakeTask = nil

        if isConnected {
            // Turn off LEDs cleanly before disconnecting
            try? transport.sendReport(SMP4000LEDState().encodeReport())
            if !isSystemPowerOff,
               restoreEventModeOnShutdown,
               let original = originalEventModeOnConnect,
               original != eventMode {
                try? transport.sendReport(SMP4000Protocol.encodeSetEventMode(original))
            }
        }
        transport.stop()
        isConnected = false
    }

    public func rehandshake() {
        guard isConnected, let desc = transport.currentDescriptor else { return }
        handshakeTask?.cancel()
        handshakeTask = Task { @MainActor [weak self] in
            await self?.performHandshake(descriptor: desc)
        }
    }

    // MARK: - LED Control

    public func setLED(_ led: SMP4000LED, mode: SMP4000LEDMode) {
        baseLEDState[led] = mode
        applyEffectiveLEDState()
    }

    public func setLEDState(_ state: SMP4000LEDState) {
        baseLEDState = state
        applyEffectiveLEDState()
    }

    public func applyLEDPreset(_ preset: SMP4000LEDPreset) {
        baseLEDState = preset.state
        applyEffectiveLEDState()
    }

    /// Temporarily overrides hardware LEDs (e.g., while dictating or muted) without losing the user's base LED layout.
    public func setStatusOverrideLED(_ state: SMP4000LEDState?) {
        overrideLEDState = state
        applyEffectiveLEDState()
    }

    private func applyEffectiveLEDState() {
        let effective = overrideLEDState ?? baseLEDState
        ledState = effective
        guard isConnected else { return }
        do {
            try transport.sendReport(effective.encodeReport())
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Event Mode

    public func setEventMode(_ mode: SMP4000EventMode) async {
        guard isConnected else { return }
        do {
            try transport.sendReport(SMP4000Protocol.encodeSetEventMode(mode))
            try? await Task.sleep(nanoseconds: 80_000_000)
            let reply = try await transport.sendCommandAndWait(.getEventMode, timeout: 1.5)
            if case let .eventMode(confirmed) = SMP4000Protocol.decodeInputReport(reply) {
                self.eventMode = confirmed
            } else {
                self.eventMode = mode
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func refreshEventMode() async {
        guard isConnected else { return }
        do {
            let reply = try await transport.sendCommandAndWait(.getEventMode, timeout: 1.5)
            if case let .eventMode(confirmed) = SMP4000Protocol.decodeInputReport(reply) {
                self.eventMode = confirmed
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Raw Protocol / Register Lab

    @discardableResult
    public func sendRawReport(_ bytes: [UInt8]) throws -> [UInt8] {
        var padded = bytes
        while padded.count < SMP4000USBConstants.reportLength { padded.append(0) }
        try transport.sendReport(padded)
        return padded
    }

    public func queryRegisterSnapshot() async {
        guard isConnected else { return }
        let readOpcodes: [SMP4000Opcode] = [
            .getMouseSensitivity,
            .isSpeechMikePremium,
            .getSerialNumber,
            .getHardwareConfigA,
            .getDeviceCodeSMP,
            .getHardwareConfigB,
            .getEventMode,
            .getPowerTimers,
            .getHardwareFlagsA,
            .getLinkState,
            .getFirmwareVersion,
            .getRFChannelA,
            .getRFChannelB,
            .getRFChannelC,
            .getSensorTelemetry,
        ]

        var entries: [SMP4000RegisterSnapshotEntry] = []
        for op in readOpcodes {
            if let reply = try? await transport.sendCommandAndWait(op, timeout: 0.35) {
                let decoded = SMP4000Protocol.describeReport(reply, direction: .incoming)
                entries.append(
                    SMP4000RegisterSnapshotEntry(
                        opcode: op.rawValue,
                        name: op.displayName,
                        bytes: reply,
                        decoded: decoded
                    )
                )
            }
        }
        self.registerSnapshot = entries
    }

    public func clearPacketLog() {
        packetLog.removeAll()
    }

    // MARK: - Handshake & Report Handling

    private func performHandshake(descriptor: SMP4000HIDDeviceDescriptor) async {
        var id = SMP4000DeviceIdentity(
            vendorID: descriptor.vendorID,
            productID: descriptor.productID,
            productName: descriptor.productName,
            usbBCDVersion: descriptor.versionNumber,
            model: .unknown,
            deviceCode: 0,
            serialNumber: nil,
            firmware: nil,
            sensorTelemetryHex: nil,
            isPremiumSeries: false
        )

        // 1. Check Premium capability (0x83)
        if let reply = try? await transport.sendCommandAndWait(.isSpeechMikePremium, timeout: 1.5),
           case let .premiumCheck(isPremium, _) = SMP4000Protocol.decodeInputReport(reply) {
            id.isPremiumSeries = isPremium
        }

        // 2. Query Device Code (0x8B for Premium+, 0x87 for SM3)
        if id.isPremiumSeries {
            if let reply = try? await transport.sendCommandAndWait(.getDeviceCodeSMP, timeout: 1.5),
               case let .deviceCodeSMP(isSO, smpa, smpt, smp) = SMP4000Protocol.decodeInputReport(reply) {
                if isSO {
                    if let soReply = try? await transport.sendCommandAndWait(.getDeviceCodeSO, timeout: 1.5),
                       case let .deviceCodeSpeechOne(soCode, _) = SMP4000Protocol.decodeInputReport(soReply) {
                        id.deviceCode = soCode
                    }
                } else {
                    id.deviceCode = max(smpa, max(smpt, smp))
                }
            }
        } else {
            if let reply = try? await transport.sendCommandAndWait(.getDeviceCodeSM3, timeout: 1.5),
               case let .deviceCodeSM3(code) = SMP4000Protocol.decodeInputReport(reply) {
                id.deviceCode = code
            }
        }
        id.model = SMP4000DeviceModel(rawValue: id.deviceCode) ?? .unknown

        // 3. Query Firmware Version (0x91)
        if let reply = try? await transport.sendCommandAndWait(.getFirmwareVersion, timeout: 1.5),
           case let .firmware(fw) = SMP4000Protocol.decodeInputReport(reply) {
            id.firmware = fw
            // Check Ambient override if firmware major == 6
            if (id.model == .smp4000 || id.model == .smp4010), fw.mainMajor == 6,
               let soReply = try? await transport.sendCommandAndWait(.getDeviceCodeSO, timeout: 1.0),
               case let .deviceCodeSpeechOne(_, ambientCode) = SMP4000Protocol.decodeInputReport(soReply),
               ambientCode != 0 {
                id.deviceCode = ambientCode
                id.model = SMP4000DeviceModel(rawValue: ambientCode) ?? id.model
            }
        }

        // 4. Query Hardware Serial Number (0x86)
        if let reply = try? await transport.sendCommandAndWait(.getSerialNumber, timeout: 1.5),
           case let .serialNumber(serial) = SMP4000Protocol.decodeInputReport(reply),
           !serial.isEmpty {
            id.serialNumber = serial
        }

        // 5. Query Live Sensor Telemetry (0x9F)
        if let reply = try? await transport.sendCommandAndWait(.getSensorTelemetry, timeout: 0.6),
           case let .sensorTelemetry(hex) = SMP4000Protocol.decodeInputReport(reply) {
            id.sensorTelemetryHex = hex
        }

        self.identity = id

        // 6. Query current Event Mode (0x8D) & optionally switch to HID Event Mode (0x00)
        if let reply = try? await transport.sendCommandAndWait(.getEventMode, timeout: 1.5),
           case let .eventMode(currentMode) = SMP4000Protocol.decodeInputReport(reply) {
            self.eventMode = currentMode
            if self.originalEventModeOnConnect == nil {
                self.originalEventModeOnConnect = currentMode
            }
            if autoSwitchToHIDMode && currentMode != .hid {
                await setEventMode(.hid)
            }
        }

        // 7. Apply active LED state
        applyEffectiveLEDState()

        // 8. Record USB hub & port topology for future software recovery
        let locID = UInt32(truncatingIfNeeded: descriptor.locationID)
        if locID != 0, let topo = SMP4000USBRecovery.detectCurrentTopology(deviceLocationID: locID) {
            self.usbTopology = topo
            self.onTopologyDetected?(topo)
        }
    }

    private func appendPacket(_ bytes: [UInt8], direction: SMP4000PacketRecord.Direction) {
        guard !isPacketLogPaused else { return }
        let record = SMP4000PacketRecord(
            direction: direction,
            bytes: bytes,
            decodedSummary: SMP4000Protocol.describeReport(bytes, direction: direction)
        )
        packetLog.append(record)
        if packetLog.count > maxPacketLogCount {
            packetLog.removeFirst(packetLog.count - maxPacketLogCount)
        }
    }

    private func processIncomingReport(_ bytes: [UInt8]) {
        appendPacket(bytes, direction: .incoming)

        switch SMP4000Protocol.decodeInputReport(bytes) {
        case let .buttons(_, nextPressed):
            let previous = pressedButtons
            guard nextPressed != previous else { return }
            pressedButtons = nextPressed

            let newlyPressed = nextPressed.subtracting(previous)
            let newlyReleased = previous.subtracting(nextPressed)
            let now = Date()

            for button in newlyPressed {
                let evt = SMP4000ButtonEdgeEvent(
                    button: button,
                    kind: .pressed,
                    allPressed: nextPressed,
                    timestamp: now
                )
                lastButtonEvent = evt
                onButtonEdge?(evt)
            }
            for button in newlyReleased {
                let evt = SMP4000ButtonEdgeEvent(
                    button: button,
                    kind: .released,
                    allPressed: nextPressed,
                    timestamp: now
                )
                lastButtonEvent = evt
                onButtonEdge?(evt)
            }

        case let .motion(state):
            guard state != motionState else { return }
            motionState = state
            onMotionChange?(state)

        case let .wirelessStatus(status):
            wirelessStatus = status
            onWirelessStatus?(status)

        case let .eventMode(mode):
            eventMode = mode

        default:
            break
        }
    }
}

// MARK: - SMP4000HIDTransportDelegate

extension SMP4000DeviceManager: SMP4000HIDTransportDelegate {
    nonisolated public func hidTransport(_ transport: SMP4000HIDTransport, didAttach descriptor: SMP4000HIDDeviceDescriptor) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isConnected = true
            self.lastError = nil
            self.handshakeTask?.cancel()
            self.handshakeTask = Task { @MainActor [weak self] in
                await self?.performHandshake(descriptor: descriptor)
            }
        }
    }

    nonisolated public func hidTransportDidDetach(_ transport: SMP4000HIDTransport) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.handshakeTask?.cancel()
            self.isConnected = false
            self.pressedButtons.removeAll()
            self.motionState = .unknown
        }
    }

    nonisolated public func hidTransport(_ transport: SMP4000HIDTransport, didReceiveReport bytes: [UInt8]) {
        Task { @MainActor [weak self] in
            self?.processIncomingReport(bytes)
        }
    }

    nonisolated public func hidTransport(_ transport: SMP4000HIDTransport, didSendReport bytes: [UInt8]) {
        Task { @MainActor [weak self] in
            self?.appendPacket(bytes, direction: .outgoing)
        }
    }
}
