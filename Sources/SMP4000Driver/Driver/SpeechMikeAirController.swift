import AppKit
import Combine
import Foundation

public struct ActivityLogItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let category: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), category: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.message = message
    }
}

/// Unified high-level controller coordinating the SMP4000 HID driver, CoreAudio mixer,
/// button remapper, per-app profile switching, motion automation, LED synchronization, and dictation engine.
@MainActor
public final class SpeechMikeAirController: ObservableObject {
    public let deviceManager: SMP4000DeviceManager
    public let audioEngine: SMP4000AudioEngine
    public let executor: ActionExecutor
    public let dictationService: DictationService
    public let permissionManager: PermissionManager

    @Published public var config: AppConfiguration {
        didSet {
            ConfigurationStore.save(config)
            deviceManager.autoSwitchToHIDMode = config.autoSwitchToHIDMode
            deviceManager.restoreEventModeOnShutdown = config.restoreEventModeOnQuit
            refreshActiveProfile()
            syncStatusLEDs()
        }
    }

    @Published public private(set) var frontmostAppName: String = ""
    @Published public private(set) var frontmostBundleID: String?
    @Published public private(set) var activeProfile: DriverProfile
    @Published public private(set) var activityLog: [ActivityLogItem] = []
    @Published public private(set) var isRecoveringUSB: Bool = false
    @Published public private(set) var lastRecoveryResult: SMP4000USBRecoveryResult?

    /// Tracks which button is currently holding down a Push-to-Talk dictation or held keystroke.
    private var activePTTButton: SMP4000Button?
    private var activePTTPressTime: Date?
    private var activeHeldKeys: [SMP4000Button: KeyCombo] = [:]
    private var mutedByMotionAutomation = false
    private var isSystemPoweringOff = false
    private var wasMonitoringMicBeforeSleep = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appActiveObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []

    public init(config: AppConfiguration = ConfigurationStore.load()) {
        let device = SMP4000DeviceManager()
        let audio = SMP4000AudioEngine()
        let exec = ActionExecutor()
        let dictation = DictationService(audioEngine: audio, executor: exec)
        let perms = PermissionManager()

        self.deviceManager = device
        self.audioEngine = audio
        self.executor = exec
        self.dictationService = dictation
        self.permissionManager = perms
        self.config = config
        self.activeProfile = config.resolvedProfile(forFrontmostBundleID: nil)

        device.autoSwitchToHIDMode = config.autoSwitchToHIDMode
        device.restoreEventModeOnShutdown = config.restoreEventModeOnQuit

        wireCallbacks()
        observeWorkspaceFrontmostApp()
        forwardChildChanges()
    }

    public func start() {
        log("Driver", "Starting Philips SMP4000 HID & CoreAudio driver")
        deviceManager.start()
        audioEngine.refresh()
        permissionManager.refresh()
        refreshActiveProfile()
    }

    public func shutdown() {
        log("Driver", isSystemPoweringOff ? "System power-off/reboot detected — shutting down safely without EEPROM Event Mode writes" : "Shutting down driver cleanly")
        if dictationService.isDictating {
            dictationService.endDictation()
        }
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        if let obs = appActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            appActiveObserver = nil
        }
        audioEngine.shutdown()
        deviceManager.shutdown(isSystemPowerOff: isSystemPoweringOff)
    }

    public func recoverUSBConnection() {
        guard !isRecoveringUSB else { return }
        isRecoveringUSB = true
        let topology = deviceManager.usbTopology ?? config.lastUSBTopology
        log("USB", "Starting software USB recovery sequence")

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await SMP4000USBRecovery.attemptRecovery(lastTopology: topology)
            self.lastRecoveryResult = result
            self.isRecoveringUSB = false
            self.audioEngine.refresh()
            if result.succeeded {
                self.log("USB", "USB recovery succeeded — device visible on USB bus")
                self.deviceManager.rehandshake()
            } else {
                self.log("USB", result.recommendation ?? "USB recovery did not detect device")
            }
        }
    }

    // MARK: - Profile & Binding Helpers

    public func refreshActiveProfile() {
        let front = NSWorkspace.shared.frontmostApplication
        frontmostAppName = front?.localizedName ?? "Desktop"
        frontmostBundleID = front?.bundleIdentifier
        activeProfile = config.resolvedProfile(forFrontmostBundleID: frontmostBundleID)
    }

    public func updateBinding(profileID: UUID, button: SMP4000Button, action: ButtonAction) {
        guard let idx = config.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        config.profiles[idx].bindings[button] = action
    }

    public func addProfile(name: String, bundleIdentifier: String? = nil, appName: String? = nil) -> DriverProfile {
        var profile = DriverProfile.defaultDictationProfile()
        profile.id = UUID()
        profile.name = name
        profile.matchedBundleIdentifier = bundleIdentifier
        profile.matchedAppName = appName
        config.profiles.append(profile)
        return profile
    }

    public func deleteProfile(id: UUID) {
        guard config.profiles.count > 1 else { return }
        config.profiles.removeAll { $0.id == id }
        if config.activeGlobalProfileID == id, let first = config.profiles.first {
            config.activeGlobalProfileID = first.id
        }
    }

    // MARK: - Wiring

    private func forwardChildChanges() {
        deviceManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        audioEngine.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        dictationService.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        permissionManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    private func observeWorkspaceFrontmostApp() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshActiveProfile()
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.log("Power", "Mac entering sleep — pausing mic monitor and clearing LEDs")
                    if self.dictationService.isDictating {
                        self.dictationService.endDictation()
                    }
                    self.wasMonitoringMicBeforeSleep = self.audioEngine.isMonitoringMic
                    if self.wasMonitoringMicBeforeSleep {
                        self.audioEngine.stopMicLevelMonitor()
                    }
                    if self.deviceManager.isConnected {
                        self.deviceManager.setStatusOverrideLED(SMP4000LEDState())
                    }
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.log("Power", "Mac woke from sleep — re-syncing HID and CoreAudio")
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    self.audioEngine.refresh()
                    self.permissionManager.refresh()
                    if self.deviceManager.isConnected {
                        self.deviceManager.rehandshake()
                        self.syncStatusLEDs()
                    }
                    if self.wasMonitoringMicBeforeSleep && !self.dictationService.isDictating {
                        self.wasMonitoringMicBeforeSleep = false
                        self.audioEngine.startMicLevelMonitor()
                    }
                }
            }
        )

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isSystemPoweringOff = true
                }
            }
        )

        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.permissionManager.refresh()
                self.audioEngine.refresh()
                self.dictationService.rescanInstalledApps(selectedExternalName: self.config.dictation.externalAppName)
            }
        }
    }

    private func wireCallbacks() {
        deviceManager.onButtonEdge = { [weak self] edge in
            self?.handleButtonEdge(edge)
        }

        deviceManager.onMotionChange = { [weak self] motion in
            self?.handleMotionChange(motion)
        }

        deviceManager.onWirelessStatus = { [weak self] status in
            self?.log("Wireless", "Status packet \(status.hexSummary)")
        }

        deviceManager.onTopologyDetected = { [weak self] topo in
            guard let self else { return }
            if self.config.lastUSBTopology != topo {
                self.config.lastUSBTopology = topo
            }
            self.log("USB", "Connected on \(topo.parentHubName) (\(topo.hubLocationHex)) Port \(topo.portNumber)")
        }

        dictationService.onDictationStateChange = { [weak self] isRecording in
            self?.log("Dictation", isRecording ? "Started dictation" : "Stopped dictation")
            self?.syncStatusLEDs()
        }
    }

    // MARK: - Button Dispatch

    private func handleButtonEdge(_ edge: SMP4000ButtonEdgeEvent) {
        let profile = activeProfile
        let action = profile.action(for: edge.button)

        switch edge.kind {
        case .pressed:
            log("Button", "\(edge.button.displayName) pressed → \(action.displayName)")
            switch action {
            case .none:
                break

            case .dictationPushToTalk:
                // Smart Hybrid Record:
                // - If already dictating (from a prior tap), pressing stops dictation.
                // - If starting now: holding >= 0.35s acts as Push-to-Talk (stops on release);
                //   a quick tap (< 0.35s) stays recording in Toggle mode until pressed again.
                if dictationService.isDictating {
                    activePTTButton = nil
                    activePTTPressTime = nil
                    dictationService.endDictation()
                } else {
                    activePTTButton = edge.button
                    activePTTPressTime = Date()
                    dictationService.beginDictation(config: config.dictation)
                }

            case .dictationToggle:
                dictationService.toggleDictation(config: config.dictation)

            case let .keystroke(combo, holdWhilePressed):
                let ok: Bool
                if holdWhilePressed {
                    activeHeldKeys[edge.button] = combo
                    ok = executor.sendKeyEvent(combo, keyDown: true)
                } else {
                    ok = executor.sendKeyTap(combo)
                }
                if !ok {
                    log("Permission", "Accessibility permission required to send \(combo.displayString)")
                }

            case .toggleMicMute:
                let muted = audioEngine.toggleInputMute()
                mutedByMotionAutomation = false
                log("Audio", muted ? "SpeechMike mic muted" : "SpeechMike mic unmuted")
                syncStatusLEDs()

            case .toggleSpeakerMute:
                let muted = audioEngine.toggleOutputMute()
                log("Audio", muted ? "SpeechMike speaker muted" : "SpeechMike speaker unmuted")

            case .setDefaultMicSpeechMike:
                let ok = audioEngine.setSpeechMikeAsDefaultInput()
                log("Audio", ok ? "Set SpeechMike as default input" : "Could not set default input")

            case let .mediaKey(media):
                executor.sendMediaKey(media)

            case let .insertText(text):
                if !executor.insertText(text) {
                    log("Permission", "Copied text to clipboard (grant Accessibility to auto-paste)")
                }

            case let .shellCommand(cmd):
                executor.runShellCommand(cmd)

            case let .launchApp(bundleID, _):
                executor.launchApp(bundleIdentifier: bundleID)

            case let .ledPreset(preset):
                deviceManager.applyLEDPreset(preset)
            }

        case .released:
            if activePTTButton == edge.button {
                let pressDuration = activePTTPressTime.map { Date().timeIntervalSince($0) } ?? 1.0
                activePTTButton = nil
                activePTTPressTime = nil
                if pressDuration >= 0.35 {
                    dictationService.endDictation()
                } else {
                    log("Dictation", "Quick tap detected — staying active (press Record again to stop)")
                }
            }
            if let heldCombo = activeHeldKeys.removeValue(forKey: edge.button) {
                executor.sendKeyEvent(heldCombo, keyDown: false)
            }
        }
    }

    // MARK: - Motion Sensor Automation

    private func handleMotionChange(_ motion: SMP4000MotionState) {
        log("Motion", motion.displayName)
        let rules = config.motionAutomation
        guard rules.enabled else { return }

        switch motion {
        case .laidDown:
            if rules.stopDictationWhenLaidDown && dictationService.isDictating {
                dictationService.endDictation()
                log("Motion", "Stopped active dictation on lay-down")
            }
            if rules.muteMicWhenLaidDown && !audioEngine.state.inputMuted {
                _ = audioEngine.setInputMuted(true)
                mutedByMotionAutomation = true
                log("Motion", "Auto-muted mic on desk")
            }

        case .pickedUp:
            if rules.unmuteMicWhenPickedUp && (mutedByMotionAutomation || audioEngine.state.inputMuted) {
                _ = audioEngine.setInputMuted(false)
                mutedByMotionAutomation = false
                log("Motion", "Auto-unmuted mic on pickup")
            }

        case .unknown:
            break
        }

        syncStatusLEDs()
    }

    // MARK: - Hardware LED State Synchronization

    public func syncStatusLEDs() {
        // Priority 1: Active Dictation -> Solid Red Record Ring
        if config.dictation.syncLEDWithDictationState && dictationService.isDictating {
            var s = SMP4000LEDState()
            s[.recordRed] = .on
            deviceManager.setStatusOverrideLED(s)
            return
        }

        // Priority 2: Mic Muted -> Ins/Ovr Red + Slow Blink Instruction Red
        if config.syncLEDWithMicMute && audioEngine.state.inputMuted {
            var s = SMP4000LEDState()
            s[.insertOverwriteRed] = .on
            if config.motionAutomation.showLEDStatusOnDesk && deviceManager.motionState == .laidDown {
                s[.instructionRed] = .blinkSlow
            }
            deviceManager.setStatusOverrideLED(s)
            return
        }

        // Priority 3: On Desk standby indicator
        if config.motionAutomation.enabled && config.motionAutomation.showLEDStatusOnDesk && deviceManager.motionState == .laidDown {
            var s = SMP4000LEDState()
            s[.recordGreen] = .blinkSlow
            deviceManager.setStatusOverrideLED(s)
            return
        }

        // Fallback: clear override so user's base LED matrix applies
        deviceManager.setStatusOverrideLED(nil)
    }

    public func log(_ category: String, _ message: String) {
        DriverLogger.log(category, message)
        activityLog.insert(ActivityLogItem(category: category, message: message), at: 0)
        if activityLog.count > 120 {
            activityLog.removeLast(activityLog.count - 120)
        }
    }
}
