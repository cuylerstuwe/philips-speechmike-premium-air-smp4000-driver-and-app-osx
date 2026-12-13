import Foundation
import IOKit
import IOKit.hid

public enum SMP4000TransportError: Error, LocalizedError, Sendable {
    case managerOpenFailed(IOReturn)
    case notConnected
    case sendFailed(IOReturn)
    case timeout(UInt8)
    case invalidReportLength(Int)

    public var errorDescription: String? {
        switch self {
        case .managerOpenFailed(let kr):
            return "Failed to open IOHIDManager (IOReturn 0x\(String(UInt32(bitPattern: kr), radix: 16)))"
        case .notConnected:
            return "No Philips SpeechMike HID device connected."
        case .sendFailed(let kr):
            return "Failed to send HID report (IOReturn 0x\(String(UInt32(bitPattern: kr), radix: 16)))"
        case .timeout(let opcode):
            return String(format: "Timed out waiting for response to opcode 0x%02X.", opcode)
        case .invalidReportLength(let len):
            return "Expected 9-byte HID report, got \(len) bytes."
        }
    }
}

public struct SMP4000HIDDeviceDescriptor: Sendable, Equatable {
    public let vendorID: Int
    public let productID: Int
    public let versionNumber: Int
    public let productName: String
    public let manufacturer: String
    public let locationID: Int
    public let maxInputReportSize: Int
    public let maxOutputReportSize: Int
}

public protocol SMP4000HIDTransportDelegate: AnyObject, Sendable {
    func hidTransport(_ transport: SMP4000HIDTransport, didAttach descriptor: SMP4000HIDDeviceDescriptor)
    func hidTransportDidDetach(_ transport: SMP4000HIDTransport)
    func hidTransport(_ transport: SMP4000HIDTransport, didReceiveReport bytes: [UInt8])
    func hidTransport(_ transport: SMP4000HIDTransport, didSendReport bytes: [UInt8])
}

/// Thread-safe, low-level IOKit HID transport running on a dedicated CFRunLoop thread.
/// Connects directly to Philips SpeechMike vendor control interface (UsagePage 0xFFA0, Usage 0x01)
/// without requiring Input Monitoring TCC authorization.
public final class SMP4000HIDTransport: @unchecked Sendable {
    public weak var delegate: SMP4000HIDTransportDelegate?

    private let stateLock = NSLock()
    private var hidThread: Thread?
    private var hidRunLoop: CFRunLoop?
    private var manager: IOHIDManager?
    private var activeDevice: IOHIDDevice?
    private var activeDescriptor: SMP4000HIDDeviceDescriptor?
    private var inputBuffer: UnsafeMutablePointer<UInt8>?
    private var isRunning: Bool = false

    private struct PendingRequest {
        let id: UUID
        let opcode: UInt8
        let continuation: CheckedContinuation<[UInt8], Error>
        let timer: DispatchSourceTimer
    }

    private var pendingRequests: [UInt8: [PendingRequest]] = [:]
    private let timeoutQueue = DispatchQueue(label: "com.local.SpeechMikeAir.hid.timeout")

    public init() {}

    deinit {
        stop()
    }

    public var isConnected: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeDevice != nil
    }

    public var currentDescriptor: SMP4000HIDDeviceDescriptor? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeDescriptor
    }

    public func start() throws {
        stateLock.lock()
        if isRunning {
            stateLock.unlock()
            return
        }
        isRunning = true
        stateLock.unlock()

        final class ErrorBox: @unchecked Sendable {
            var error: Error?
        }
        let startupSemaphore = DispatchSemaphore(value: 0)
        let errorBox = ErrorBox()

        let thread = Thread { [weak self] in
            guard let self else {
                startupSemaphore.signal()
                return
            }
            self.runHIDLoop { error in
                errorBox.error = error
                startupSemaphore.signal()
            }
        }
        thread.name = "com.local.SpeechMikeAir.IOHIDRunLoop"
        thread.qualityOfService = .userInteractive

        stateLock.lock()
        self.hidThread = thread
        stateLock.unlock()

        thread.start()
        startupSemaphore.wait()

        if let error = errorBox.error {
            stop()
            throw error
        }
    }

    public func stop() {
        stateLock.lock()
        let wasRunning = isRunning
        isRunning = false
        let runLoop = hidRunLoop
        let pending = pendingRequests
        pendingRequests.removeAll()
        stateLock.unlock()

        for (_, list) in pending {
            for req in list {
                req.timer.cancel()
                req.continuation.resume(throwing: SMP4000TransportError.notConnected)
            }
        }

        guard wasRunning else { return }

        if let runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) { [weak self] in
                self?.teardownOnRunLoop()
                CFRunLoopStop(runLoop)
            }
            CFRunLoopWakeUp(runLoop)
        }
    }

    /// Sends a 9-byte output report to Report ID 0 on the vendor HID interface.
    public func sendReport(_ bytes: [UInt8]) throws {
        var padded = bytes
        if padded.count < SMP4000USBConstants.reportLength {
            padded.append(contentsOf: repeatElement(UInt8(0), count: SMP4000USBConstants.reportLength - padded.count))
        } else if padded.count > SMP4000USBConstants.reportLength {
            throw SMP4000TransportError.invalidReportLength(padded.count)
        }

        stateLock.lock()
        guard let device = activeDevice else {
            stateLock.unlock()
            throw SMP4000TransportError.notConnected
        }
        stateLock.unlock()

        let ret: IOReturn = padded.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return kIOReturnBadArgument
            }
            return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, base, padded.count)
        }

        guard ret == kIOReturnSuccess else {
            throw SMP4000TransportError.sendFailed(ret)
        }

        delegate?.hidTransport(self, didSendReport: padded)
    }

    /// Sends a command and awaits the first input report whose byte 0 matches `opcode`.
    public func sendCommandAndWait(
        _ opcode: UInt8,
        payload: [UInt8] = [],
        timeout: TimeInterval = 2.0
    ) async throws -> [UInt8] {
        let report = SMP4000Protocol.encodeCommand(opcode, payload: payload)
        let reqID = UUID()

        return try await withCheckedThrowingContinuation { continuation in
            let timer = DispatchSource.makeTimerSource(queue: timeoutQueue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.stateLock.lock()
                if var list = self.pendingRequests[opcode],
                   let idx = list.firstIndex(where: { $0.id == reqID }) {
                    let removed = list.remove(at: idx)
                    if list.isEmpty {
                        self.pendingRequests.removeValue(forKey: opcode)
                    } else {
                        self.pendingRequests[opcode] = list
                    }
                    self.stateLock.unlock()
                    removed.timer.cancel()
                    removed.continuation.resume(throwing: SMP4000TransportError.timeout(opcode))
                } else {
                    self.stateLock.unlock()
                }
            }

            let pending = PendingRequest(id: reqID, opcode: opcode, continuation: continuation, timer: timer)
            stateLock.lock()
            pendingRequests[opcode, default: []].append(pending)
            stateLock.unlock()

            timer.resume()

            do {
                try self.sendReport(report)
            } catch {
                self.stateLock.lock()
                if var list = self.pendingRequests[opcode],
                   let idx = list.firstIndex(where: { $0.id == reqID }) {
                    let removed = list.remove(at: idx)
                    if list.isEmpty {
                        self.pendingRequests.removeValue(forKey: opcode)
                    } else {
                        self.pendingRequests[opcode] = list
                    }
                    self.stateLock.unlock()
                    removed.timer.cancel()
                    removed.continuation.resume(throwing: error)
                } else {
                    self.stateLock.unlock()
                }
            }
        }
    }

    public func sendCommandAndWait(
        _ opcode: SMP4000Opcode,
        payload: [UInt8] = [],
        timeout: TimeInterval = 2.0
    ) async throws -> [UInt8] {
        try await sendCommandAndWait(opcode.rawValue, payload: payload, timeout: timeout)
    }

    // MARK: - Private RunLoop Setup

    private func runHIDLoop(onReady: (Error?) -> Void) {
        guard let runLoop = CFRunLoopGetCurrent() else {
            onReady(SMP4000TransportError.managerOpenFailed(kIOReturnError))
            return
        }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        let matching: [String: Any] = [
            kIOHIDVendorIDKey: SMP4000USBConstants.philipsVendorID,
            kIOHIDPrimaryUsagePageKey: SMP4000USBConstants.vendorUsagePage,
            kIOHIDPrimaryUsageKey: SMP4000USBConstants.vendorUsage,
        ]
        IOHIDManagerSetDeviceMatching(mgr, matching as CFDictionary)

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, Self.deviceMatchedCallback, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, Self.deviceRemovedCallback, ctx)
        IOHIDManagerScheduleWithRunLoop(mgr, runLoop, CFRunLoopMode.defaultMode.rawValue)

        let kr = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        guard kr == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(mgr, runLoop, CFRunLoopMode.defaultMode.rawValue)
            onReady(SMP4000TransportError.managerOpenFailed(kr))
            return
        }

        stateLock.lock()
        self.hidRunLoop = runLoop
        self.manager = mgr
        stateLock.unlock()

        // Pick up any already-connected matching device synchronously before signaling ready
        if let devices = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> {
            for device in devices {
                handleDeviceMatched(device)
            }
        }

        onReady(nil)
        CFRunLoopRun()
    }

    private func teardownOnRunLoop() {
        stateLock.lock()
        let dev = activeDevice
        let mgr = manager
        let buf = inputBuffer
        activeDevice = nil
        activeDescriptor = nil
        manager = nil
        inputBuffer = nil
        hidRunLoop = nil
        hidThread = nil
        stateLock.unlock()

        if let dev {
            var dummy: UInt8 = 0
            IOHIDDeviceRegisterInputReportCallback(dev, &dummy, 0, nil, nil)
        }
        if let mgr, let rl = CFRunLoopGetCurrent() {
            IOHIDManagerUnscheduleFromRunLoop(mgr, rl, CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        buf?.deallocate()
    }

    private func handleDeviceMatched(_ device: IOHIDDevice) {
        let vendorID = Self.intProperty(device, kIOHIDVendorIDKey as CFString) ?? 0
        let productID = Self.intProperty(device, kIOHIDProductIDKey as CFString) ?? 0
        guard vendorID == SMP4000USBConstants.philipsVendorID,
              SMP4000USBConstants.supportedProductIDs.contains(productID) else {
            return
        }

        let descriptor = SMP4000HIDDeviceDescriptor(
            vendorID: vendorID,
            productID: productID,
            versionNumber: Self.intProperty(device, kIOHIDVersionNumberKey as CFString) ?? 0,
            productName: Self.stringProperty(device, kIOHIDProductKey as CFString) ?? "Philips SpeechMike",
            manufacturer: Self.stringProperty(device, kIOHIDManufacturerKey as CFString) ?? "Philips Speech Processing",
            locationID: Self.intProperty(device, kIOHIDLocationIDKey as CFString) ?? 0,
            maxInputReportSize: max(Self.intProperty(device, kIOHIDMaxInputReportSizeKey as CFString) ?? 9, 9),
            maxOutputReportSize: max(Self.intProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) ?? 9, 9)
        )

        stateLock.lock()
        if let existing = activeDevice, existing == device {
            stateLock.unlock()
            return
        }
        inputBuffer?.deallocate()
        let bufSize = max(descriptor.maxInputReportSize, 64)
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        inputBuffer = buffer
        activeDevice = device
        activeDescriptor = descriptor
        stateLock.unlock()

        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, CFIndex(bufSize), Self.inputReportCallback, ctx)
        delegate?.hidTransport(self, didAttach: descriptor)
    }

    private func handleDeviceRemoved(_ device: IOHIDDevice) {
        stateLock.lock()
        guard let active = activeDevice, active == device else {
            stateLock.unlock()
            return
        }
        activeDevice = nil
        activeDescriptor = nil
        let pending = pendingRequests
        pendingRequests.removeAll()
        stateLock.unlock()

        for (_, list) in pending {
            for req in list {
                req.timer.cancel()
                req.continuation.resume(throwing: SMP4000TransportError.notConnected)
            }
        }

        delegate?.hidTransportDidDetach(self)
    }

    private func handleInputReport(_ bytes: [UInt8]) {
        if let opcode = bytes.first {
            stateLock.lock()
            if var list = pendingRequests[opcode], !list.isEmpty {
                let first = list.removeFirst()
                if list.isEmpty {
                    pendingRequests.removeValue(forKey: opcode)
                } else {
                    pendingRequests[opcode] = list
                }
                stateLock.unlock()
                first.timer.cancel()
                first.continuation.resume(returning: bytes)
            } else {
                stateLock.unlock()
            }
        }

        delegate?.hidTransport(self, didReceiveReport: bytes)
    }

    // MARK: - C Callbacks

    private static let deviceMatchedCallback: IOHIDDeviceCallback = { ctx, _, _, device in
        guard let ctx else { return }
        let transport = Unmanaged<SMP4000HIDTransport>.fromOpaque(ctx).takeUnretainedValue()
        transport.handleDeviceMatched(device)
    }

    private static let deviceRemovedCallback: IOHIDDeviceCallback = { ctx, _, _, device in
        guard let ctx else { return }
        let transport = Unmanaged<SMP4000HIDTransport>.fromOpaque(ctx).takeUnretainedValue()
        transport.handleDeviceRemoved(device)
    }

    private static let inputReportCallback: IOHIDReportCallback = { ctx, _, _, _, _, report, reportLength in
        guard let ctx, reportLength > 0 else { return }
        let transport = Unmanaged<SMP4000HIDTransport>.fromOpaque(ctx).takeUnretainedValue()
        let bytes = Array(UnsafeBufferPointer(start: report, count: Int(reportLength)))
        transport.handleInputReport(bytes)
    }

    // MARK: - Property Helpers

    private static func intProperty(_ device: IOHIDDevice, _ key: CFString) -> Int? {
        guard let raw = IOHIDDeviceGetProperty(device, key),
              CFGetTypeID(raw) == CFNumberGetTypeID() else {
            return nil
        }
        var val: Int = 0
        CFNumberGetValue((raw as! CFNumber), .sInt64Type, &val)
        return val
    }

    private static func stringProperty(_ device: IOHIDDevice, _ key: CFString) -> String? {
        guard let raw = IOHIDDeviceGetProperty(device, key),
              CFGetTypeID(raw) == CFStringGetTypeID() else {
            return nil
        }
        return raw as? String
    }
}
