import AVFoundation
import CoreAudio
import Foundation

public struct SMP4000AudioEndpoint: Equatable, Sendable {
    public let deviceID: AudioDeviceID
    public let name: String
    public let uid: String
    public let sampleRate: Double
    public let channels: Int
    public let isInput: Bool
}

public struct SMP4000AudioState: Equatable, Sendable {
    public var inputEndpoint: SMP4000AudioEndpoint?
    public var outputEndpoint: SMP4000AudioEndpoint?
    public var inputVolume: Float = 0.30
    public var inputVolumeDB: Float = 11.5
    public var inputMinDB: Float = 4.0
    public var inputMaxDB: Float = 29.0
    public var inputMuted: Bool = false
    public var outputVolume: Float = 0.60
    public var outputVolumeDB: Float = 0.0
    public var outputMinDB: Float = -18.0
    public var outputMaxDB: Float = 12.0
    public var outputMuted: Bool = false
    public var isDefaultInput: Bool = false
    public var isDefaultOutput: Bool = false
    public var currentDefaultInputName: String = ""
    public var currentDefaultOutputName: String = ""

    /// True 0.0 dB unity gain scalar for input if 0.0 dB lies inside the hardware preamp range; nil for SMP4000 (+4..+29 dB).
    public var inputUnityScalar: Float? {
        SMP4000AudioEngine.scalarForTargetDB(0.0, minDB: inputMinDB, maxDB: inputMaxDB)
    }

    /// True 0.0 dB unity gain scalar for output (0.60 / 60% on SMP4000's -18..+12 dB speaker range).
    public var outputUnityScalar: Float? {
        SMP4000AudioEngine.scalarForTargetDB(0.0, minDB: outputMinDB, maxDB: outputMaxDB)
    }

    /// Nominal default input gain scalar: 0.0 dB unity if supported by hardware, else Philips SMP4000 factory nominal (+11.5 dB / 30%).
    public var recommendedDefaultInputScalar: Float {
        inputUnityScalar ?? SMP4000AudioEngine.factoryDefaultInputScalar
    }

    public var recommendedDefaultInputDB: Float {
        inputUnityScalar != nil ? 0.0 : SMP4000AudioEngine.factoryDefaultInputDB
    }
}

/// Real-time lock-free state for the direct CoreAudio HAL input IOProc.
private final class HALInputMeterState: @unchecked Sendable {
    let deviceID: AudioDeviceID
    var procID: AudioDeviceIOProcID?
    var callbackCount: Int = 0
    var nonZeroSamplesTotal: Int = 0
    var windowPeakRMS: Float = 0
    var lastLoggedStats: Bool = false

    init(deviceID: AudioDeviceID) {
        self.deviceID = deviceID
    }
}

/// Real-time state for direct CoreAudio HAL speaker chime synthesis.
private final class HALSpeakerToneState: @unchecked Sendable {
    let deviceID: AudioDeviceID
    let sampleRate: Double
    let leadInSamples: Int
    let toneSamples: Int
    var procID: AudioDeviceIOProcID?
    var sampleIndex: Int = 0

    init(deviceID: AudioDeviceID, sampleRate: Double) {
        self.deviceID = deviceID
        self.sampleRate = sampleRate > 0 ? sampleRate : 44100.0
        self.leadInSamples = Int(self.sampleRate * 0.08) // wake wireless RF audio path cleanly
        self.toneSamples = Int(self.sampleRate * 0.60)
    }
}

/// Direct CoreAudio HAL driver and audio router for Philips SpeechMike USB Audio Input (Microphone) and Output (Speaker).
@MainActor
public final class SMP4000AudioEngine: ObservableObject {
    @Published public private(set) var state = SMP4000AudioState()
    @Published public private(set) var micLevel: Float = 0.0
    @Published public private(set) var micDBFS: Float = -100.0
    @Published public private(set) var micReceivingDigitalSilence: Bool = false
    @Published public private(set) var isMonitoringMic: Bool = false
    @Published public private(set) var isPlayingTestTone: Bool = false
    @Published public private(set) var lastAudioError: String?

    /// Philips SMP4000 factory power-on nominal preamp gain (+11.5 dB / 30% on its +4..+29 dB hardware preamp).
    nonisolated public static let factoryDefaultInputScalar: Float = 0.30
    nonisolated public static let factoryDefaultInputDB: Float = 11.5

    /// Computes linear scalar (0..1) corresponding to `targetDB` within `[minDB, maxDB]`, or nil if out of hardware range.
    nonisolated public static func scalarForTargetDB(_ targetDB: Float, minDB: Float, maxDB: Float) -> Float? {
        guard maxDB > minDB, targetDB >= minDB, targetDB <= maxDB else { return nil }
        return (targetDB - minDB) / (maxDB - minDB)
    }

    /// Converts linear RMS amplitude to a responsive 0..1 logarithmic dBFS meter value (-55 dB .. -3 dB).
    nonisolated public static func normalizedLevel(fromRMS rms: Float) -> Float {
        guard rms > 1e-6 else { return 0 }
        let db = 20.0 * log10(rms)
        let minDB: Float = -55.0
        let maxDB: Float = -3.0
        return max(0.0, min(1.0, (db - minDB) / (maxDB - minDB)))
    }

    private var savedDefaultInputDeviceID: AudioDeviceID?
    private var devicesListenerInstalled = false
    private var defaultInputListenerInstalled = false
    private var defaultOutputListenerInstalled = false

    private var devicesListenerBlock: AudioObjectPropertyListenerBlock?
    private var defaultInputListenerBlock: AudioObjectPropertyListenerBlock?
    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?
    private var watchedInputID: AudioDeviceID?
    private var watchedOutputID: AudioDeviceID?
    private var devicePropListenerBlock: AudioObjectPropertyListenerBlock?

    private var activeMeter: HALInputMeterState?
    private var activeTone: HALSpeakerToneState?
    private var toneStopTask: Task<Void, Never>?

    public init() {
        refresh()
        installSystemListeners()
    }

    public func shutdown() {
        stopMicLevelMonitor()
        stopSpeakerTone(restoreMute: false)
        removeSystemListeners()
    }

    public func refresh() {
        let allIDs = Self.allAudioDeviceIDs()
        var foundInput: SMP4000AudioEndpoint?
        var foundOutput: SMP4000AudioEndpoint?

        for id in allIDs {
            let name = Self.deviceName(id)
            let uid = Self.deviceUID(id)
            let isSpeechMike = name.localizedCaseInsensitiveContains("SpeechMike") ||
                uid.localizedCaseInsensitiveContains("Philips Speech") ||
                uid.localizedCaseInsensitiveContains("SpeechMike")
            guard isSpeechMike else { continue }

            let rate = Self.sampleRate(id)
            let inChannels = Self.channelCount(id, scope: kAudioDevicePropertyScopeInput)
            let outChannels = Self.channelCount(id, scope: kAudioDevicePropertyScopeOutput)

            if inChannels > 0 {
                foundInput = SMP4000AudioEndpoint(
                    deviceID: id,
                    name: name,
                    uid: uid,
                    sampleRate: rate,
                    channels: inChannels,
                    isInput: true
                )
            }
            if outChannels > 0 {
                foundOutput = SMP4000AudioEndpoint(
                    deviceID: id,
                    name: name,
                    uid: uid,
                    sampleRate: rate,
                    channels: outChannels,
                    isInput: false
                )
            }
        }

        let defaultIn = Self.defaultDevice(isInput: true)
        let defaultOut = Self.defaultDevice(isInput: false)

        var next = SMP4000AudioState()
        next.inputEndpoint = foundInput
        next.outputEndpoint = foundOutput
        if let foundInput {
            let vol = Self.volume(foundInput.deviceID, scope: kAudioDevicePropertyScopeInput) ?? Self.factoryDefaultInputScalar
            let range = Self.volumeRangeDB(foundInput.deviceID, scope: kAudioDevicePropertyScopeInput) ?? (4.0, 29.0)
            let db = Self.volumeDB(foundInput.deviceID, scope: kAudioDevicePropertyScopeInput) ?? (range.min + vol * (range.max - range.min))
            next.inputVolume = vol
            next.inputMinDB = range.min
            next.inputMaxDB = range.max
            next.inputVolumeDB = db
            next.inputMuted = Self.isMuted(foundInput.deviceID, scope: kAudioDevicePropertyScopeInput) ?? false
            next.isDefaultInput = (defaultIn == foundInput.deviceID)
        }
        if let foundOutput {
            let vol = Self.volume(foundOutput.deviceID, scope: kAudioDevicePropertyScopeOutput) ?? 0.60
            let range = Self.volumeRangeDB(foundOutput.deviceID, scope: kAudioDevicePropertyScopeOutput) ?? (-18.0, 12.0)
            let db = Self.volumeDB(foundOutput.deviceID, scope: kAudioDevicePropertyScopeOutput) ?? (range.min + vol * (range.max - range.min))
            next.outputVolume = vol
            next.outputMinDB = range.min
            next.outputMaxDB = range.max
            next.outputVolumeDB = db
            next.outputMuted = Self.isMuted(foundOutput.deviceID, scope: kAudioDevicePropertyScopeOutput) ?? false
            next.isDefaultOutput = (defaultOut == foundOutput.deviceID)
        }
        next.currentDefaultInputName = defaultIn.map(Self.deviceName) ?? "None"
        next.currentDefaultOutputName = defaultOut.map(Self.deviceName) ?? "None"

        self.state = next
        syncDevicePropertyListeners(inputID: foundInput?.deviceID, outputID: foundOutput?.deviceID)
    }

    // MARK: - Controls

    @discardableResult
    public func setInputVolume(_ scalar: Float) -> Bool {
        guard let id = state.inputEndpoint?.deviceID else { return false }
        let clamped = max(0, min(1, scalar))
        let ok = Self.setVolume(id, scope: kAudioDevicePropertyScopeInput, value: clamped)
        if ok {
            state.inputVolume = clamped
            state.inputVolumeDB = Self.volumeDB(id, scope: kAudioDevicePropertyScopeInput)
                ?? (state.inputMinDB + clamped * (state.inputMaxDB - state.inputMinDB))
        }
        return ok
    }

    @discardableResult
    public func resetInputGainToDefault() -> Bool {
        let target = state.recommendedDefaultInputScalar
        let ok = setInputVolume(target)
        if state.inputMuted {
            _ = setInputMuted(false)
        }
        return ok
    }

    @discardableResult
    public func setInputMuted(_ muted: Bool) -> Bool {
        guard let id = state.inputEndpoint?.deviceID else { return false }
        let ok = Self.setMute(id, scope: kAudioDevicePropertyScopeInput, muted: muted)
        if ok { state.inputMuted = muted }
        return ok
    }

    @discardableResult
    public func toggleInputMute() -> Bool {
        let next = !state.inputMuted
        _ = setInputMuted(next)
        return state.inputMuted
    }

    @discardableResult
    public func setOutputVolume(_ scalar: Float) -> Bool {
        guard let id = state.outputEndpoint?.deviceID else { return false }
        let clamped = max(0, min(1, scalar))
        let ok = Self.setVolume(id, scope: kAudioDevicePropertyScopeOutput, value: clamped)
        if ok {
            state.outputVolume = clamped
            state.outputVolumeDB = Self.volumeDB(id, scope: kAudioDevicePropertyScopeOutput)
                ?? (state.outputMinDB + clamped * (state.outputMaxDB - state.outputMinDB))
        }
        return ok
    }

    @discardableResult
    public func resetOutputVolumeToUnity() -> Bool {
        let target = state.outputUnityScalar ?? 0.60
        return setOutputVolume(target)
    }

    @discardableResult
    public func setOutputMuted(_ muted: Bool) -> Bool {
        guard let id = state.outputEndpoint?.deviceID else { return false }
        let ok = Self.setMute(id, scope: kAudioDevicePropertyScopeOutput, muted: muted)
        if ok { state.outputMuted = muted }
        return ok
    }

    @discardableResult
    public func toggleOutputMute() -> Bool {
        let next = !state.outputMuted
        _ = setOutputMuted(next)
        return state.outputMuted
    }

    @discardableResult
    public func setSpeechMikeAsDefaultInput() -> Bool {
        guard let id = state.inputEndpoint?.deviceID else { return false }
        let ok = Self.setDefaultDevice(id, isInput: true)
        refresh()
        return ok
    }

    @discardableResult
    public func setSpeechMikeAsDefaultOutput() -> Bool {
        guard let id = state.outputEndpoint?.deviceID else { return false }
        let ok = Self.setDefaultDevice(id, isInput: false)
        refresh()
        return ok
    }

    public func beginTemporarySpeechMikeInput() {
        refresh()
        guard let speechMikeID = state.inputEndpoint?.deviceID else { return }
        let currentDefault = Self.defaultDevice(isInput: true)
        if let currentDefault, currentDefault != speechMikeID {
            savedDefaultInputDeviceID = currentDefault
            _ = Self.setDefaultDevice(speechMikeID, isInput: true)
            refresh()
        }
        if state.inputMuted {
            _ = setInputMuted(false)
        }
    }

    public func endTemporarySpeechMikeInput() {
        guard let previousID = savedDefaultInputDeviceID else { return }
        savedDefaultInputDeviceID = nil
        _ = Self.setDefaultDevice(previousID, isInput: true)
        refresh()
    }

    // MARK: - Direct CoreAudio HAL IOProc Mic VU Meter (No AudioUnit / No Frame-Size Limits)

    public func startMicLevelMonitor() {
        guard !isMonitoringMic else { return }
        lastAudioError = nil
        micReceivingDigitalSilence = false

        let auth = AVCaptureDevice.authorizationStatus(for: .audio)
        if auth == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor [weak self] in
                    if granted {
                        self?.startMicLevelMonitor()
                    } else {
                        self?.lastAudioError = "Microphone access denied. Enable SpeechMike Air in System Settings → Privacy & Security → Microphone."
                    }
                }
            }
            return
        } else if auth != .authorized {
            lastAudioError = "Microphone access not authorized. Enable SpeechMike Air in System Settings → Privacy & Security → Microphone."
            return
        }

        refresh()
        guard let inputDeviceID = state.inputEndpoint?.deviceID else {
            lastAudioError = "SpeechMike microphone endpoint not detected."
            return
        }
        if state.inputMuted {
            _ = setInputMuted(false)
        }

        let meter = HALInputMeterState(deviceID: inputDeviceID)
        var procID: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, inputDeviceID, nil) { [weak self] _, inInputData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            meter.callbackCount += 1

            var rms: Float = 0
            var peak: Float = 0
            var nonZero = 0
            if let first = abl.first, let mData = first.mData {
                let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                let ptr = mData.assumingMemoryBound(to: Float.self)
                var sumSq: Float = 0
                for i in 0..<count {
                    let s = ptr[i]
                    if s != 0 { nonZero += 1 }
                    let a = abs(s)
                    if a > peak { peak = a }
                    sumSq += s * s
                }
                rms = sqrt(sumSq / max(Float(count), 1))
            }

            meter.nonZeroSamplesTotal += nonZero
            if rms > meter.windowPeakRMS {
                meter.windowPeakRMS = rms
            }

            if !meter.lastLoggedStats && meter.callbackCount == 25 {
                meter.lastLoggedStats = true
                let db = meter.windowPeakRMS > 1e-6 ? 20.0 * log10(meter.windowPeakRMS) : -100.0
                DriverLogger.log("AudioEngine", String(format: "HAL IOProc mic telemetry (25 callbacks): nonZero=%d peak=%.5f dBFS=%.1f", meter.nonZeroSamplesTotal, peak, db))
            }

            // Throttle SwiftUI updates to ~21 Hz (every 4th HAL callback) for crisp, smooth VU animation
            if meter.callbackCount % 4 == 0 {
                let reportedRMS = meter.windowPeakRMS
                meter.windowPeakRMS = 0
                let level = SMP4000AudioEngine.normalizedLevel(fromRMS: reportedRMS)
                let db = reportedRMS > 1e-6 ? 20.0 * log10(reportedRMS) : -100.0
                let allZeros = meter.callbackCount >= 32 && meter.nonZeroSamplesTotal == 0

                Task { @MainActor [weak self] in
                    guard let self, self.isMonitoringMic else { return }
                    self.micLevel = level
                    self.micDBFS = db
                    self.micReceivingDigitalSilence = allZeros
                    if allZeros && self.lastAudioError == nil {
                        self.lastAudioError = "macOS is delivering all-zero digital silence to this app (usually a stale Microphone permission after rebuild). Toggle SpeechMike Air off/on in System Settings → Privacy & Security → Microphone."
                    } else if !allZeros && self.micReceivingDigitalSilence == false,
                              self.lastAudioError?.contains("digital silence") == true {
                        self.lastAudioError = nil
                    }
                }
            }
        }

        guard createStatus == noErr, let validProcID = procID else {
            lastAudioError = "CoreAudio HAL AudioDeviceCreateIOProcID failed (OSStatus \(createStatus))."
            DriverLogger.log("AudioEngine", "AudioDeviceCreateIOProcID failed: \(createStatus)")
            return
        }

        meter.procID = validProcID
        let startStatus = AudioDeviceStart(inputDeviceID, validProcID)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(inputDeviceID, validProcID)
            lastAudioError = "CoreAudio HAL AudioDeviceStart failed (OSStatus \(startStatus))."
            DriverLogger.log("AudioEngine", "AudioDeviceStart failed: \(startStatus)")
            return
        }

        self.activeMeter = meter
        self.isMonitoringMic = true
        DriverLogger.log("AudioEngine", "Started direct CoreAudio HAL IOProc mic monitor on deviceID=\(inputDeviceID)")
    }

    public func stopMicLevelMonitor() {
        if let meter = activeMeter {
            if let procID = meter.procID {
                AudioDeviceStop(meter.deviceID, procID)
                AudioDeviceDestroyIOProcID(meter.deviceID, procID)
            }
            activeMeter = nil
        }
        isMonitoringMic = false
        micLevel = 0.0
        micDBFS = -100.0
        micReceivingDigitalSilence = false
    }

    // MARK: - Direct CoreAudio HAL IOProc Speaker Chime (Guaranteed Full Playback, Zero Early Cutoff)

    public func playSpeakerTestChime() {
        guard !isPlayingTestTone else { return }
        refresh()
        guard let outEndpoint = state.outputEndpoint else {
            lastAudioError = "SpeechMike built-in speaker endpoint not detected."
            return
        }
        let outID = outEndpoint.deviceID

        let wasMuted = state.outputMuted
        if wasMuted {
            _ = setOutputMuted(false)
        }
        if state.outputVolume < 0.15 {
            _ = setOutputVolume(0.60)
        }

        let tone = HALSpeakerToneState(deviceID: outID, sampleRate: outEndpoint.sampleRate)
        var procID: AudioDeviceIOProcID?
        let createStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, outID, nil) { _, _, _, outOutputData, _ in
            let abl = UnsafeMutableAudioBufferListPointer(outOutputData)
            guard let first = abl.first, let mData = first.mData else { return }
            let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let ptr = mData.assumingMemoryBound(to: Float.self)
            let rate = tone.sampleRate
            let leadIn = tone.leadInSamples
            let total = leadIn + tone.toneSamples

            for i in 0..<count {
                let idx = tone.sampleIndex
                tone.sampleIndex += 1
                if idx < leadIn || idx >= total {
                    ptr[i] = 0
                } else {
                    let t = Double(idx - leadIn) / rate
                    let freq = t < 0.24 ? 587.33 : 880.0 // D5 -> A5 chime
                    let segT = t < 0.24 ? t : (t - 0.24)
                    let env = Float(min(1.0, segT / 0.015) * exp(-segT * 5.5))
                    ptr[i] = Float(sin(2.0 * Double.pi * freq * t)) * env * 0.48
                }
            }
        }

        guard createStatus == noErr, let validProcID = procID else {
            lastAudioError = "Could not open SMP4000 speaker HAL IOProc (OSStatus \(createStatus))."
            if wasMuted { _ = setOutputMuted(true) }
            return
        }

        tone.procID = validProcID
        let startStatus = AudioDeviceStart(outID, validProcID)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(outID, validProcID)
            lastAudioError = "Could not start SMP4000 speaker playback (OSStatus \(startStatus))."
            if wasMuted { _ = setOutputMuted(true) }
            return
        }

        self.activeTone = tone
        self.isPlayingTestTone = true
        DriverLogger.log("AudioEngine", "Playing direct HAL IOProc test chime on SMP4000 speaker deviceID=\(outID)")

        toneStopTask?.cancel()
        toneStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 820_000_000)
            self?.stopSpeakerTone(restoreMute: wasMuted)
        }
    }

    private func stopSpeakerTone(restoreMute: Bool) {
        toneStopTask?.cancel()
        toneStopTask = nil
        if let tone = activeTone {
            if let procID = tone.procID {
                AudioDeviceStop(tone.deviceID, procID)
                AudioDeviceDestroyIOProcID(tone.deviceID, procID)
            }
            activeTone = nil
        }
        isPlayingTestTone = false
        if restoreMute {
            _ = setOutputMuted(true)
        }
    }

    // MARK: - CoreAudio System & Device Listeners

    private func installSystemListeners() {
        let sysObj = AudioObjectID(kAudioObjectSystemObject)

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &devicesAddr, DispatchQueue.main, devBlock) == noErr {
            devicesListenerBlock = devBlock
            devicesListenerInstalled = true
        }

        var defInAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defInBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &defInAddr, DispatchQueue.main, defInBlock) == noErr {
            defaultInputListenerBlock = defInBlock
            defaultInputListenerInstalled = true
        }

        var defOutAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defOutBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &defOutAddr, DispatchQueue.main, defOutBlock) == noErr {
            defaultOutputListenerBlock = defOutBlock
            defaultOutputListenerInstalled = true
        }
    }

    private func removeSystemListeners() {
        syncDevicePropertyListeners(inputID: nil, outputID: nil)
        let sysObj = AudioObjectID(kAudioObjectSystemObject)
        if devicesListenerInstalled, let block = devicesListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, DispatchQueue.main, block)
            devicesListenerInstalled = false
        }
        if defaultInputListenerInstalled, let block = defaultInputListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, DispatchQueue.main, block)
            defaultInputListenerInstalled = false
        }
        if defaultOutputListenerInstalled, let block = defaultOutputListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, DispatchQueue.main, block)
            defaultOutputListenerInstalled = false
        }
    }

    private func syncDevicePropertyListeners(inputID: AudioDeviceID?, outputID: AudioDeviceID?) {
        let block = devicePropListenerBlock ?? { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        devicePropListenerBlock = block

        if watchedInputID != inputID {
            if let old = watchedInputID {
                removeDeviceListeners(id: old, scope: kAudioDevicePropertyScopeInput, block: block)
            }
            watchedInputID = inputID
            if let new = inputID {
                addDeviceListeners(id: new, scope: kAudioDevicePropertyScopeInput, block: block)
            }
        }
        if watchedOutputID != outputID {
            if let old = watchedOutputID {
                removeDeviceListeners(id: old, scope: kAudioDevicePropertyScopeOutput, block: block)
            }
            watchedOutputID = outputID
            if let new = outputID {
                addDeviceListeners(id: new, scope: kAudioDevicePropertyScopeOutput, block: block)
            }
        }
    }

    private func addDeviceListeners(id: AudioDeviceID, scope: AudioObjectPropertyScope, block: @escaping AudioObjectPropertyListenerBlock) {
        for sel in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
            var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(id, &addr, DispatchQueue.main, block)
        }
    }

    private func removeDeviceListeners(id: AudioDeviceID, scope: AudioObjectPropertyScope, block: @escaping AudioObjectPropertyListenerBlock) {
        for sel in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
            var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(id, &addr, DispatchQueue.main, block)
        }
    }

    // MARK: - CoreAudio Low-Level Helpers

    public static func allAudioDeviceIDs() -> [AudioDeviceID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else {
            return []
        }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids
    }

    public static func deviceName(_ id: AudioDeviceID) -> String {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &unmanaged) == noErr,
              let cf = unmanaged?.takeUnretainedValue() else {
            return ""
        }
        return cf as String
    }

    public static func deviceUID(_ id: AudioDeviceID) -> String {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &unmanaged) == noErr,
              let cf = unmanaged?.takeUnretainedValue() else {
            return ""
        }
        return cf as String
    }

    public static func sampleRate(_ id: AudioDeviceID) -> Double {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate) == noErr else { return 0 }
        return rate
    }

    public static func channelCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = raw.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    public static func defaultDevice(isInput: Bool) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr else {
            return nil
        }
        return id
    }

    @discardableResult
    public static func setDefaultDevice(_ id: AudioDeviceID, isInput: Bool) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var mutableID = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, size, &mutableID) == noErr
    }

    public static func volume(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float? {
        for elem: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: scope, mElement: elem)
            if AudioObjectHasProperty(id, &addr) {
                var value: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr {
                    return value
                }
            }
        }
        return nil
    }

    public static func volumeDB(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float? {
        for elem: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeDecibels, mScope: scope, mElement: elem)
            if AudioObjectHasProperty(id, &addr) {
                var value: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr {
                    return value
                }
            }
        }
        return nil
    }

    public static func volumeRangeDB(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> (min: Float, max: Float)? {
        for elem: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeRangeDecibels, mScope: scope, mElement: elem)
            if AudioObjectHasProperty(id, &addr) {
                var range = AudioValueRange()
                var size = UInt32(MemoryLayout<AudioValueRange>.size)
                if AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &range) == noErr {
                    return (Float(range.mMinimum), Float(range.mMaximum))
                }
            }
        }
        return nil
    }

    @discardableResult
    public static func setVolume(_ id: AudioDeviceID, scope: AudioObjectPropertyScope, value: Float) -> Bool {
        for elem: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: scope, mElement: elem)
            if AudioObjectHasProperty(id, &addr) {
                var settable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(id, &addr, &settable) == noErr && settable.boolValue {
                    var v = Float32(value)
                    let size = UInt32(MemoryLayout<Float32>.size)
                    if AudioObjectSetPropertyData(id, &addr, 0, nil, size, &v) == noErr {
                        return true
                    }
                }
            }
        }
        return false
    }

    public static func isMuted(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool? {
        for elem: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: scope, mElement: elem)
            if AudioObjectHasProperty(id, &addr) {
                var value: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr {
                    return value != 0
                }
            }
        }
        return nil
    }

    @discardableResult
    public static func setMute(_ id: AudioDeviceID, scope: AudioObjectPropertyScope, muted: Bool) -> Bool {
        for elem: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: scope, mElement: elem)
            if AudioObjectHasProperty(id, &addr) {
                var settable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(id, &addr, &settable) == noErr && settable.boolValue {
                    var v: UInt32 = muted ? 1 : 0
                    let size = UInt32(MemoryLayout<UInt32>.size)
                    if AudioObjectSetPropertyData(id, &addr, 0, nil, size, &v) == noErr {
                        return true
                    }
                }
            }
        }
        return false
    }
}
