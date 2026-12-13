import AppKit
import AVFoundation
import CoreAudio
import Foundation
import Speech

public struct DictationTranscriptEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let text: String
    public let backend: DictationBackend

    public init(id: UUID = UUID(), timestamp: Date = Date(), text: String, backend: DictationBackend) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.backend = backend
    }
}

public struct DetectedDictationApp: Identifiable, Equatable, Sendable {
    public var id: String { bundleIdentifier }
    public let name: String
    public let bundleIdentifier: String
    public let appPath: String
    public let suggestedHotkey: KeyCombo
    public let isRunning: Bool
}

public struct ExternalAppDiagnostic: Equatable, Sendable {
    public let appName: String
    public let isRunning: Bool
    public let bundleIdentifier: String?
    public let audioRoutingWarning: String?
}

/// Non-isolated real-time audio capture bridge using direct CoreAudio HAL IOProc
/// to pull native 44.1 kHz mono Float32 PCM straight from the Philips SMP4000 into SFSpeechRecognizer.
final class HALSpeechCaptureContext: @unchecked Sendable {
    let deviceID: AudioDeviceID
    let pcmFormat: AVAudioFormat
    let request: SFSpeechAudioBufferRecognitionRequest
    var procID: AudioDeviceIOProcID?
    var callbackCount: Int = 0
    var nonZeroTotal: Int = 0
    var windowPeakRMS: Float = 0

    init(
        deviceID: AudioDeviceID,
        pcmFormat: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest
    ) {
        self.deviceID = deviceID
        self.pcmFormat = pcmFormat
        self.request = request
    }
}

/// Dual-mode dictation engine supporting:
/// 1. External dictation app bridge (VoiceInk, MacWhisper, TypeWhisper, Superwhisper, custom global hotkey)
///    with live running/accessibility/mic-routing diagnostics, SpeechMike mic auto-routing & LED sync.
/// 2. Built-in native Apple Speech recognition capturing directly from the SMP4000 CoreAudio HAL device
///    (immune to macOS default-input switching races).
@MainActor
public final class DictationService: ObservableObject {
    @Published public private(set) var isDictating: Bool = false
    @Published public private(set) var liveTranscript: String = ""
    @Published public private(set) var liveAudioLevel: Float = 0.0
    @Published public private(set) var statusLabel: String = "Idle"
    @Published public private(set) var lastError: String?
    @Published public private(set) var history: [DictationTranscriptEntry] = []
    @Published public private(set) var detectedExternalApps: [DetectedDictationApp] = []
    @Published public private(set) var externalDiagnostic: ExternalAppDiagnostic?

    private let audioEngineController: SMP4000AudioEngine
    private let executor: ActionExecutor
    private var activeConfig: DictationConfig = DictationConfig()

    // Direct HAL -> Apple Speech capture state
    private var captureContext: HALSpeechCaptureContext?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var finalInsertedForSession = false
    private var didFallbackFromOnDevice = false
    private var finalizeTimerTask: Task<Void, Never>?

    public var onDictationStateChange: ((Bool) -> Void)?

    public init(audioEngine: SMP4000AudioEngine, executor: ActionExecutor) {
        self.audioEngineController = audioEngine
        self.executor = executor
        rescanInstalledApps()
    }

    public func rescanInstalledApps(selectedExternalName: String? = nil) {
        detectedExternalApps = Self.scanInstalledDictationApps()
        if let selectedExternalName {
            refreshExternalDiagnostic(for: selectedExternalName)
        }
    }

    public func refreshExternalDiagnostic(for appName: String) {
        let matched = detectedExternalApps.first { $0.name.localizedCaseInsensitiveCompare(appName) == .orderedSame }
        let running = NSWorkspace.shared.runningApplications.contains { app in
            if let bid = matched?.bundleIdentifier, app.bundleIdentifier == bid { return true }
            return app.localizedName?.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }

        var warning: String?
        if appName.localizedCaseInsensitiveContains("VoiceInk") {
            warning = Self.inspectVoiceInkAudioRoutingWarning()
        }

        externalDiagnostic = ExternalAppDiagnostic(
            appName: appName,
            isRunning: running,
            bundleIdentifier: matched?.bundleIdentifier,
            audioRoutingWarning: warning
        )
    }

    public func launchExternalApp(named appName: String) {
        if let matched = detectedExternalApps.first(where: { $0.name.localizedCaseInsensitiveCompare(appName) == .orderedSame }) {
            executor.launchApp(bundleIdentifier: matched.bundleIdentifier)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.rescanInstalledApps(selectedExternalName: appName)
            }
        }
    }

    public func sendExternalHotkeyTest(config: DictationConfig) {
        lastError = nil
        refreshExternalDiagnostic(for: config.externalAppName)
        guard executor.canPostEvents else {
            lastError = "Accessibility permission is required to send \(config.externalHotkey.displayString) to \(config.externalAppName). Enable SpeechMike Air in System Settings → Privacy & Security → Accessibility."
            return
        }
        _ = executor.sendKeyTap(config.externalHotkey)
    }

    // MARK: - Start / Stop Dictation

    public func beginDictation(config: DictationConfig) {
        guard !isDictating else { return }
        activeConfig = config
        lastError = nil
        liveTranscript = ""
        liveAudioLevel = 0
        finalInsertedForSession = false
        didFallbackFromOnDevice = false
        finalizeTimerTask?.cancel()

        // Always make sure the SpeechMike mic isn't muted when starting dictation
        audioEngineController.refresh()
        if audioEngineController.state.inputMuted {
            _ = audioEngineController.setInputMuted(false)
        }

        switch config.backend {
        case .externalAppBridge:
            refreshExternalDiagnostic(for: config.externalAppName)

            guard executor.canPostEvents else {
                lastError = "Cannot send \(config.externalHotkey.displayString) to \(config.externalAppName): Accessibility permission not granted. Enable SpeechMike Air in System Settings → Privacy & Security → Accessibility."
                statusLabel = "Accessibility needed"
                return
            }

            if let diag = externalDiagnostic, !diag.isRunning {
                lastError = "\(config.externalAppName) is not running. Launch \(config.externalAppName) first, or switch to Built-in Apple Speech."
                statusLabel = "\(config.externalAppName) not running"
                return
            }

            if config.autoSwitchMicToSpeechMike {
                audioEngineController.beginTemporarySpeechMikeInput()
            }

            isDictating = true
            statusLabel = "Dictating via \(config.externalAppName) (\(config.externalHotkey.displayString))"
            onDictationStateChange?(true)

            switch config.externalHotkeyBehavior {
            case .holdKeyWhileTalking:
                _ = executor.sendKeyEvent(config.externalHotkey, keyDown: true)
            case .pressToStartAndPressToStop:
                _ = executor.sendKeyTap(config.externalHotkey)
            }

        case .appleSpeechOnDevice:
            startAppleSpeechSession(config: config, forceOnDevice: config.preferOnDeviceRecognition)
        }
    }

    public func endDictation() {
        guard isDictating else { return }
        let config = activeConfig

        switch config.backend {
        case .externalAppBridge:
            switch config.externalHotkeyBehavior {
            case .holdKeyWhileTalking:
                _ = executor.sendKeyEvent(config.externalHotkey, keyDown: false)
            case .pressToStartAndPressToStop:
                _ = executor.sendKeyTap(config.externalHotkey)
            }
            isDictating = false
            liveAudioLevel = 0
            statusLabel = "Idle"
            onDictationStateChange?(false)

            if config.autoSwitchMicToSpeechMike {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    self?.audioEngineController.endTemporarySpeechMikeInput()
                }
            }

        case .appleSpeechOnDevice:
            stopAppleSpeechSession(insertFinal: config.autoPasteAppleSpeechResult)
        }
    }

    public func toggleDictation(config: DictationConfig) {
        if isDictating {
            endDictation()
        } else {
            beginDictation(config: config)
        }
    }

    public func clearHistory() {
        history.removeAll()
    }

    // MARK: - Built-in Apple Speech (Direct CoreAudio HAL Capture from SMP4000)

    private func startAppleSpeechSession(config: DictationConfig, forceOnDevice: Bool) {
        // 1. Ensure Microphone permission is granted first
        let micAuth = AVCaptureDevice.authorizationStatus(for: .audio)
        if micAuth == .notDetermined {
            statusLabel = "Requesting Microphone permission…"
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor [weak self] in
                    if granted {
                        self?.startAppleSpeechSession(config: config, forceOnDevice: forceOnDevice)
                    } else {
                        self?.lastError = "Microphone access denied. Enable SpeechMike Air in System Settings → Privacy & Security → Microphone."
                        self?.statusLabel = "Microphone denied"
                    }
                }
            }
            return
        } else if micAuth != .authorized {
            lastError = "Microphone access not authorized. Enable SpeechMike Air in System Settings → Privacy & Security → Microphone."
            statusLabel = "Microphone needed"
            return
        }

        // 2. Ensure Speech Recognition permission is granted
        let speechAuth = SFSpeechRecognizer.authorizationStatus()
        if speechAuth == .notDetermined {
            statusLabel = "Requesting Speech Recognition permission…"
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                Task { @MainActor [weak self] in
                    if status == .authorized {
                        self?.startAppleSpeechSession(config: config, forceOnDevice: forceOnDevice)
                    } else {
                        self?.lastError = "Speech Recognition permission denied. Enable SpeechMike Air in System Settings → Privacy & Security → Speech Recognition."
                        self?.statusLabel = "Speech permission denied"
                    }
                }
            }
            return
        } else if speechAuth != .authorized {
            lastError = "Speech Recognition permission not granted. Enable SpeechMike Air in System Settings → Privacy & Security → Speech Recognition."
            statusLabel = "Speech permission needed"
            return
        }

        // 3. Configure recognizer
        let locale = Locale(identifier: config.appleSpeechLocaleIdentifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            lastError = "Apple Speech Recognizer unavailable for locale \(locale.identifier)."
            statusLabel = "Recognizer unavailable"
            return
        }

        // 4. Find SMP4000 Input Device ID (fallback to system default input if disconnected)
        audioEngineController.refresh()
        guard let inputDeviceID = audioEngineController.state.inputEndpoint?.deviceID ?? SMP4000AudioEngine.defaultDevice(isInput: true) else {
            lastError = "No microphone audio input device available."
            statusLabel = "No microphone"
            return
        }

        // Stop standalone VU monitor if running so it doesn't compete for the HAL device
        if audioEngineController.isMonitoringMic {
            audioEngineController.stopMicLevelMonitor()
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        let useOnDevice = forceOnDevice && recognizer.supportsOnDeviceRecognition
        if useOnDevice {
            request.requiresOnDeviceRecognition = true
        }

        // 5. Open dedicated HAL AudioUnit directly on the SMP4000 device (no default-input race!)
        guard let ctx = createHALCaptureUnit(deviceID: inputDeviceID, request: request) else {
            lastError = "Failed to open CoreAudio HAL input stream on SpeechMike."
            statusLabel = "Audio open failed"
            return
        }

        self.captureContext = ctx
        self.recognitionRequest = request
        self.isDictating = true
        self.statusLabel = useOnDevice ? "Listening (On-Device Apple Speech)" : "Listening (Apple Speech)"
        DriverLogger.log("Dictation", "Started Apple Speech HAL session on deviceID=\(inputDeviceID) onDevice=\(useOnDevice) locale=\(locale.identifier)")
        onDictationStateChange?(true)

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    if !text.isEmpty {
                        self.liveTranscript = text
                    }
                    if result.isFinal {
                        self.finalizeTimerTask?.cancel()
                        self.finalizeTranscript(self.liveTranscript, shouldInsert: self.activeConfig.autoPasteAppleSpeechResult)
                    }
                }
                if let error {
                    let msg = error.localizedDescription
                    DriverLogger.log("Dictation", "Apple Speech callback error (onDevice=\(useOnDevice)): \(msg)")
                    // If on-device model isn't installed/available yet, automatically retry with standard Apple Speech
                    if useOnDevice && !self.didFallbackFromOnDevice && self.isDictating {
                        DriverLogger.log("Dictation", "Retrying Apple Speech with server-assisted recognition")
                        self.didFallbackFromOnDevice = true
                        self.teardownHALCapture()
                        self.recognitionRequest?.endAudio()
                        self.recognitionTask?.cancel()
                        self.recognitionTask = nil
                        self.isDictating = false
                        self.startAppleSpeechSession(config: config, forceOnDevice: false)
                        return
                    }
                    if self.isDictating {
                        self.lastError = msg
                    }
                }
            }
        }
    }

    private func createHALCaptureUnit(
        deviceID: AudioDeviceID,
        request: SFSpeechAudioBufferRecognitionRequest
    ) -> HALSpeechCaptureContext? {
        let rate = SMP4000AudioEngine.sampleRate(deviceID)
        let effectiveRate = rate > 0 ? rate : 44100.0
        guard let avFormat = AVAudioFormat(standardFormatWithSampleRate: effectiveRate, channels: 1) else {
            return nil
        }

        let ctx = HALSpeechCaptureContext(deviceID: deviceID, pcmFormat: avFormat, request: request)
        var procID: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, nil) { [weak self] _, inInputData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            guard let first = abl.first, let mData = first.mData else { return }
            let channelCount = max(Int(first.mNumberChannels), 1)
            let totalFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let frameCount = totalFloats / channelCount
            guard frameCount > 0,
                  let pcmBuffer = AVAudioPCMBuffer(pcmFormat: ctx.pcmFormat, frameCapacity: AVAudioFrameCount(frameCount)),
                  let dst = pcmBuffer.floatChannelData?[0] else {
                return
            }
            pcmBuffer.frameLength = AVAudioFrameCount(frameCount)
            let src = mData.assumingMemoryBound(to: Float.self)

            var sumSq: Float = 0
            var nonZero = 0
            for i in 0..<frameCount {
                let sample = src[i * channelCount]
                dst[i] = sample
                if sample != 0 { nonZero += 1 }
                sumSq += sample * sample
            }
            ctx.request.append(pcmBuffer)

            ctx.callbackCount += 1
            ctx.nonZeroTotal += nonZero
            let rms = sqrt(sumSq / max(Float(frameCount), 1))
            if rms > ctx.windowPeakRMS { ctx.windowPeakRMS = rms }

            if ctx.callbackCount == 25 {
                let db = ctx.windowPeakRMS > 1e-6 ? 20.0 * log10(ctx.windowPeakRMS) : -100.0
                DriverLogger.log("Dictation", String(format: "HAL speech capture telemetry (25 callbacks): nonZero=%d dBFS=%.1f", ctx.nonZeroTotal, db))
            }

            if ctx.callbackCount % 4 == 0 {
                let level = SMP4000AudioEngine.normalizedLevel(fromRMS: ctx.windowPeakRMS)
                ctx.windowPeakRMS = 0
                let silent = ctx.callbackCount >= 32 && ctx.nonZeroTotal == 0
                Task { @MainActor [weak self] in
                    guard let self, self.isDictating else { return }
                    self.liveAudioLevel = level
                    if silent && self.lastError == nil {
                        self.lastError = "SpeechMike HAL stream is delivering digital silence (0.000). Re-approve Microphone access for SpeechMike Air in System Settings → Privacy & Security → Microphone."
                    }
                }
            }
        }

        guard createStatus == noErr, let validProcID = procID else {
            DriverLogger.log("Dictation", "HAL speech capture AudioDeviceCreateIOProcID failed: \(createStatus)")
            return nil
        }

        ctx.procID = validProcID
        let startStatus = AudioDeviceStart(deviceID, validProcID)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(deviceID, validProcID)
            DriverLogger.log("Dictation", "HAL speech capture AudioDeviceStart failed: \(startStatus)")
            return nil
        }

        return ctx
    }

    private func teardownHALCapture() {
        if let ctx = captureContext {
            if let procID = ctx.procID {
                AudioDeviceStop(ctx.deviceID, procID)
                AudioDeviceDestroyIOProcID(ctx.deviceID, procID)
            }
            captureContext = nil
        }
        liveAudioLevel = 0
    }

    private func stopAppleSpeechSession(insertFinal: Bool) {
        teardownHALCapture()
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        isDictating = false
        statusLabel = "Finalizing…"
        onDictationStateChange?(false)

        // Allow up to 0.7s for SFSpeechRecognizer to deliver final punctuation/words before committing
        finalizeTimerTask?.cancel()
        finalizeTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self else { return }
            self.finalizeTranscript(self.liveTranscript, shouldInsert: insertFinal)
            self.statusLabel = "Idle"
            self.recognitionTask?.cancel()
            self.recognitionTask = nil
        }
    }

    private func finalizeTranscript(_ raw: String, shouldInsert: Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !finalInsertedForSession else {
            statusLabel = "Idle"
            return
        }
        finalInsertedForSession = true
        statusLabel = "Idle"
        history.insert(DictationTranscriptEntry(text: trimmed, backend: .appleSpeechOnDevice), at: 0)
        if history.count > 50 {
            history.removeLast(history.count - 50)
        }
        if shouldInsert {
            let pasted = executor.insertText(trimmed)
            if !pasted {
                lastError = "Transcript copied to clipboard — grant Accessibility permission to auto-paste into the active app."
            }
        }
    }

    // MARK: - External Dictation App Discovery & VoiceInk Diagnostics

    public static func scanInstalledDictationApps() -> [DetectedDictationApp] {
        let candidates: [(name: String, path: String, fallbackBundle: String, hotkey: KeyCombo)] = [
            ("VoiceInk", "/Applications/VoiceInk.app", "com.prakashjoshipax.VoiceInk", .optionSpace),
            ("MacWhisper", "/Applications/MacWhisper.app", "com.goodsnooze.MacWhisper", .optionSpace),
            ("TypeWhisper", "/Applications/TypeWhisper.app", "com.typewhisper.TypeWhisper", .optionSpace),
            ("Superwhisper", "/Applications/Superwhisper.app", "com.superduper.superwhisper", .optionSpace),
            ("Wispr Flow", "/Applications/Wispr Flow.app", "com.electron.wispr-flow", .optionSpace),
        ]

        let runningApps = NSWorkspace.shared.runningApplications
        var found: [DetectedDictationApp] = []
        let fm = FileManager.default
        for item in candidates {
            if fm.fileExists(atPath: item.path) {
                let bundle = Bundle(path: item.path)
                let bid = bundle?.bundleIdentifier ?? item.fallbackBundle
                let isRunning = runningApps.contains {
                    $0.bundleIdentifier == bid ||
                    $0.localizedName?.localizedCaseInsensitiveCompare(item.name) == .orderedSame
                }
                found.append(
                    DetectedDictationApp(
                        name: item.name,
                        bundleIdentifier: bid,
                        appPath: item.path,
                        suggestedHotkey: item.hotkey,
                        isRunning: isRunning
                    )
                )
            }
        }
        return found
    }

    private static func inspectVoiceInkAudioRoutingWarning() -> String? {
        guard let defaults = UserDefaults(suiteName: "com.prakashjoshipax.VoiceInk") else { return nil }
        let mode = defaults.string(forKey: "audioInputMode") ?? ""
        guard mode == "Prioritized" || mode == "Custom" else { return nil }

        let selectedUID = defaults.string(forKey: "selectedAudioDeviceUID") ?? ""
        if selectedUID.localizedCaseInsensitiveContains("SpeechMike") || selectedUID.localizedCaseInsensitiveContains("Philips") {
            return nil
        }

        if let data = defaults.data(forKey: "prioritizedDevices"),
           let str = String(data: data, encoding: .utf8),
           str.localizedCaseInsensitiveContains("SpeechMike") {
            return nil
        }

        return "VoiceInk is currently set to Audio Input Mode '\(mode)' (active mic: \(selectedUID.isEmpty ? "non-SpeechMike" : selectedUID.components(separatedBy: ":").dropFirst().prefix(2).joined(separator: " "))), which ignores macOS System Default Input. In VoiceInk → Audio Input, switch to System Default or add 'SpeechMike III' at Priority #1."
    }
}
