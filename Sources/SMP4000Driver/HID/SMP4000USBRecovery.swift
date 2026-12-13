import Foundation
import IOKit
import IOKit.usb

/// Snapshot of the USB hub topology where the Philips SMP4000 was last seen connected.
public struct SMP4000USBTopologyRecord: Equatable, Codable, Sendable {
    public var deviceLocationID: UInt32
    public var parentHubVendorID: Int
    public var parentHubProductID: Int
    public var parentHubLocationID: UInt32
    public var parentHubName: String
    public var portNumber: UInt16
    public var supportsPerPortPower: Bool
    public var lastSeenAt: Date

    public init(
        deviceLocationID: UInt32,
        parentHubVendorID: Int,
        parentHubProductID: Int,
        parentHubLocationID: UInt32,
        parentHubName: String,
        portNumber: UInt16,
        supportsPerPortPower: Bool,
        lastSeenAt: Date = Date()
    ) {
        self.deviceLocationID = deviceLocationID
        self.parentHubVendorID = parentHubVendorID
        self.parentHubProductID = parentHubProductID
        self.parentHubLocationID = parentHubLocationID
        self.parentHubName = parentHubName
        self.portNumber = portNumber
        self.supportsPerPortPower = supportsPerPortPower
        self.lastSeenAt = lastSeenAt
    }

    public var locationHex: String {
        String(format: "0x%08X", deviceLocationID)
    }

    public var hubLocationHex: String {
        String(format: "0x%08X", parentHubLocationID)
    }
}

public struct SMP4000USBRecoveryResult: Sendable {
    public let succeeded: Bool
    public let deviceVisibleOnUSB: Bool
    public let portConnected: Bool
    public let steps: [String]
    public let recommendation: String?
}

/// Low-level IOKit.usb topology inspector and software recovery engine for wedged Philips SMP4000 USB connections.
/// Performs:
/// 1. Direct `USBDeviceReEnumerate` / `ResetDevice` if the SMP4000 is still present on the USB bus.
/// 2. USB 2.0 Hub Class `SET_FEATURE(PORT_RESET)` on the last known hub port.
/// 3. Dual-companion (USB 2.0 + USB 3.x) `CLEAR_FEATURE(PORT_POWER)` → delay → `SET_FEATURE(PORT_POWER)` cycle
///    to cut physical VBUS on PPPS-capable hubs without touching ports that host other active devices.
public enum SMP4000USBRecovery {
    private static var kIOUSBDeviceUserClientTypeID: CFUUID? {
        CFUUIDGetConstantUUIDWithBytes(
            nil,
            0x9D, 0xC7, 0xB7, 0x80, 0x9E, 0xC0, 0x11, 0xD4,
            0xA5, 0x4F, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61
        )
    }
    private static var kIOCFPlugInInterfaceID: CFUUID? {
        CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
            0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F
        )
    }
    private static var kIOUSBDeviceInterfaceID187: CFUUID? {
        CFUUIDGetConstantUUIDWithBytes(
            nil,
            0x3C, 0x9E, 0xE1, 0xEB, 0x24, 0x02, 0x11, 0xB2,
            0x8E, 0x7E, 0x00, 0x0A, 0x27, 0x80, 0x1E, 0x86
        )
    }
    private static var kIOUSBDeviceInterfaceID: CFUUID? {
        CFUUIDGetConstantUUIDWithBytes(
            nil,
            0x5C, 0x81, 0x87, 0xD0, 0x9E, 0xF3, 0x11, 0xD4,
            0x8B, 0x45, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61
        )
    }

    /// Inspects the IOKit USB tree to capture the exact parent hub & port of the currently connected Philips device.
    public static func detectCurrentTopology(deviceLocationID: UInt32) -> SMP4000USBTopologyRecord? {
        guard let devService = findUSBService(vendorID: SMP4000USBConstants.philipsVendorID, locationID: deviceLocationID) else {
            return nil
        }
        defer { IOObjectRelease(devService) }

        // Walk up IOService plane to locate parent AppleUSB*HubPort (for port number) and parent hub IOUSBHostDevice
        var current: io_registry_entry_t = devService
        IOObjectRetain(current)
        var portNumber: UInt16 = 0
        var hubService: io_registry_entry_t = 0

        for _ in 0..<8 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 else {
                break
            }
            IOObjectRelease(current)
            current = parent

            if portNumber == 0, let portData = registryDataProperty(current, key: "port"), portData.count >= 1 {
                portNumber = UInt16(portData[0])
            }

            if let bDeviceClass = registryIntProperty(current, key: "bDeviceClass"), bDeviceClass == 9,
               let hubVID = registryIntProperty(current, key: "idVendor"),
               let hubPID = registryIntProperty(current, key: "idProduct"),
               let hubLoc = registryIntProperty(current, key: "locationID") {
                hubService = current
                IOObjectRetain(hubService)

                let hubName = registryStringProperty(current, key: "USB Product Name") ?? "USB Hub"
                let ppsm = queryHubPerPortPower(service: hubService)
                IOObjectRelease(current)
                IOObjectRelease(hubService)

                return SMP4000USBTopologyRecord(
                    deviceLocationID: deviceLocationID,
                    parentHubVendorID: hubVID,
                    parentHubProductID: hubPID,
                    parentHubLocationID: UInt32(truncatingIfNeeded: hubLoc),
                    parentHubName: hubName,
                    portNumber: portNumber > 0 ? portNumber : inferPortNumber(deviceLocation: deviceLocationID, hubLocation: UInt32(truncatingIfNeeded: hubLoc)),
                    supportsPerPortPower: ppsm
                )
            }
        }
        IOObjectRelease(current)
        return nil
    }

    /// Checks whether any Philips (0x0911) USB device is currently enumerated in the macOS IOKit USB registry.
    public static func isPhilipsDevicePresentOnUSB() -> Bool {
        if let svc = findUSBService(vendorID: SMP4000USBConstants.philipsVendorID, locationID: nil) {
            IOObjectRelease(svc)
            return true
        }
        return false
    }

    /// Runs a multi-stage software USB recovery sequence off the main thread.
    public static func attemptRecovery(lastTopology: SMP4000USBTopologyRecord?) async -> SMP4000USBRecoveryResult {
        await Task.detached(priority: .userInitiated) {
            runRecoverySync(lastTopology: lastTopology)
        }.value
    }

    private static func runRecoverySync(lastTopology: SMP4000USBTopologyRecord?) -> SMP4000USBRecoveryResult {
        var steps: [String] = []

        // Stage 1: If Philips USB device IS enumerated on USB (e.g., HID interface wedged), re-enumerate it directly!
        if let philipsSvc = findUSBService(vendorID: SMP4000USBConstants.philipsVendorID, locationID: nil) {
            defer { IOObjectRelease(philipsSvc) }
            steps.append("Philips USB device found in IOKit USB tree — attempting USBDeviceReEnumerate…")
            if let dev = openDeviceInterface187(service: philipsSvc) {
                defer { _ = dev.pointee.pointee.Release(dev) }
                let openRet = dev.pointee.pointee.USBDeviceOpen(dev)
                if openRet == kIOReturnSuccess {
                    let reenumRet = dev.pointee.pointee.USBDeviceReEnumerate(dev, 0)
                    _ = dev.pointee.pointee.USBDeviceClose(dev)
                    steps.append(String(format: "USBDeviceReEnumerate returned 0x%X", UInt32(bitPattern: reenumRet)))
                    Thread.sleep(forTimeInterval: 1.5)
                    let present = isPhilipsDevicePresentOnUSB()
                    return SMP4000USBRecoveryResult(
                        succeeded: present,
                        deviceVisibleOnUSB: present,
                        portConnected: present,
                        steps: steps,
                        recommendation: present ? nil : "Device did not return after re-enumeration; replug USB cable."
                    )
                } else {
                    steps.append(String(format: "Direct USBDeviceOpen returned 0x%X (interface busy); falling back to hub port reset.", UInt32(bitPattern: openRet)))
                }
            }
        } else {
            steps.append("No Philips USB device (VID 0x0911) currently enumerated in macOS IOKit.")
        }

        guard let topo = lastTopology, topo.portNumber > 0 else {
            return SMP4000USBRecoveryResult(
                succeeded: false,
                deviceVisibleOnUSB: isPhilipsDevicePresentOnUSB(),
                portConnected: false,
                steps: steps + ["No prior USB hub port topology cached yet. Connect the SMP4000 once so the driver learns its hub/port."],
                recommendation: "Unplug and replug the SMP4000 USB cable once; the driver will record its USB hub topology for future automated recovery."
            )
        }

        steps.append("Target hub: \(topo.parentHubName) (VID 0x\(String(format: "%04X", topo.parentHubVendorID)) PID 0x\(String(format: "%04X", topo.parentHubProductID)) @ \(topo.hubLocationHex)) Port \(topo.portNumber)")

        guard let hubSvc = findUSBService(vendorID: topo.parentHubVendorID, productID: topo.parentHubProductID, locationID: topo.parentHubLocationID),
              let hubDev = openDeviceInterface(service: hubSvc) else {
            steps.append("Could not locate parent USB hub \(topo.hubLocationHex) in IOKit.")
            return SMP4000USBRecoveryResult(
                succeeded: false,
                deviceVisibleOnUSB: false,
                portConnected: false,
                steps: steps,
                recommendation: "Check that the dock/hub is connected, then unplug & replug the SMP4000 USB cable."
            )
        }
        defer {
            _ = hubDev.pointee.pointee.Release(hubDev)
            IOObjectRelease(hubSvc)
        }

        // Stage 2: Dual-companion (USB 2.0 + USB 3.x) PORT_POWER OFF → 1.5s → ON cycle
        // (Uses PORT_POWER rather than raw PORT_RESET so AppleUSB20Hub receives C_PORT_CONNECTION
        // and cleanly re-addresses & re-enumerates the port.)
        let companionSvc = findCompanionSuperSpeedHub(forUSB2Hub: topo)
        let companionDev = companionSvc.flatMap { openDeviceInterface(service: $0) }
        defer {
            if let companionDev { _ = companionDev.pointee.pointee.Release(companionDev) }
            if let companionSvc { IOObjectRelease(companionSvc) }
        }

        let off2 = sendPortFeature(hubDev, set: false, feature: 8, port: topo.portNumber)
        steps.append(String(format: "USB2 Hub Port %d PORT_POWER OFF (ret=0x%X)", topo.portNumber, UInt32(bitPattern: off2)))

        var cycledCompanionPorts: [UInt16] = []
        if let companionDev {
            // Only power-cycle companion port(s) that have NO active connected device (conn == 0)
            let ssPorts = queryHubPortCount(dev: companionDev, isSuperSpeed: true)
            if ssPorts >= topo.portNumber {
                let (st, _) = readPortStatus(companionDev, port: topo.portNumber)
                if (st & 0x0001) == 0 {
                    _ = sendPortFeature(companionDev, set: false, feature: 8, port: topo.portNumber)
                    cycledCompanionPorts.append(topo.portNumber)
                }
            }
            if !cycledCompanionPorts.isEmpty {
                steps.append("USB3 Companion Hub Port \(cycledCompanionPorts.map(String.init).joined(separator: ",")) PORT_POWER OFF")
            }
        }

        Thread.sleep(forTimeInterval: 1.5)

        if let companionDev {
            for p in cycledCompanionPorts {
                _ = sendPortFeature(companionDev, set: true, feature: 8, port: p)
            }
        }
        let on2 = sendPortFeature(hubDev, set: true, feature: 8, port: topo.portNumber)
        steps.append(String(format: "Restored PORT_POWER ON to Port %d (ret=0x%X), waiting for enumeration…", topo.portNumber, UInt32(bitPattern: on2)))
        Thread.sleep(forTimeInterval: 2.5)

        let (finalStatus, _) = readPortStatus(hubDev, port: topo.portNumber)
        let conn = (finalStatus & 0x0001) != 0
        let present = isPhilipsDevicePresentOnUSB()
        steps.append(String(format: "Post-cycle Port %d status=0x%04X (conn=%d) · Philips on USB=%@", topo.portNumber, finalStatus, conn ? 1 : 0, present ? "YES" : "NO"))

        let advice: String?
        if present {
            advice = nil
        } else if topo.parentHubVendorID == 0x2188 {
            advice = "Port \(topo.portNumber) still shows conn=0. CalDigit TS4 offline-charging ports keep physical 5V VBUS energized even when USB PORT_POWER is cleared. Unplug/replug the SMP4000 cable (or place a true PPPS uhubctl-compatible USB hub / direct Mac port / 5V dock PSU in the chain for hands-free cold resets)."
        } else {
            advice = "Port \(topo.portNumber) still shows conn=0 after software power cycle. Unplug and replug the SMP4000 USB cable to cold-boot the dock."
        }

        return SMP4000USBRecoveryResult(
            succeeded: present,
            deviceVisibleOnUSB: present,
            portConnected: conn,
            steps: steps,
            recommendation: advice
        )
    }

    // MARK: - Low-Level IOKit USB Helpers

    private static func findUSBService(vendorID: Int, productID: Int? = nil, locationID: UInt32?) -> io_service_t? {
        // Match all IOUSBDevice/IOUSBHostDevice nodes and filter in Swift because IOUSBHostFamily
        // ignores vendor-only matching dictionaries when idProduct is omitted.
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOUSBDeviceClassName), &iter) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iter) }

        var svc = IOIteratorNext(iter)
        while svc != 0 {
            let vid = registryIntProperty(svc, key: "idVendor")
            let pid = registryIntProperty(svc, key: "idProduct")
            let loc = registryIntProperty(svc, key: "locationID").map { UInt32(truncatingIfNeeded: $0) }

            let matchesVID = (vid == vendorID)
            let matchesPID = (productID == nil || pid == productID)
            let matchesLoc = (locationID == nil || loc == locationID)

            if matchesVID && matchesPID && matchesLoc {
                return svc
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        return nil
    }

    private static func findCompanionSuperSpeedHub(forUSB2Hub topo: SMP4000USBTopologyRecord) -> io_service_t? {
        // Known CalDigit TS4 pairing: USB2 0x5510/0x5511/0x5512 ↔ USB3 0x5500/0x5501/0x5502
        if topo.parentHubVendorID == 0x2188 && (topo.parentHubProductID & 0xFFF0) == 0x5510 {
            let companionPID = topo.parentHubProductID - 0x0010
            return findUSBService(vendorID: 0x2188, productID: companionPID, locationID: nil)
        }
        return nil
    }

    private static func openDeviceInterface(service: io_service_t) -> UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>>? {
        var plugInPtr: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugInPtr, &score) == kIOReturnSuccess,
              let plugIn = plugInPtr else { return nil }
        defer { _ = plugIn.pointee?.pointee.Release(plugIn) }

        var devPtr: UnsafeMutableRawPointer?
        let qr = withUnsafeMutablePointer(to: &devPtr) { ptr in
            plugIn.pointee!.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), ptr)
        }
        guard qr == S_OK, let rawDev = devPtr else { return nil }
        return rawDev.assumingMemoryBound(to: UnsafeMutablePointer<IOUSBDeviceInterface>.self)
    }

    private static func openDeviceInterface187(service: io_service_t) -> UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface187>>? {
        var plugInPtr: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugInPtr, &score) == kIOReturnSuccess,
              let plugIn = plugInPtr else { return nil }
        defer { _ = plugIn.pointee?.pointee.Release(plugIn) }

        var devPtr: UnsafeMutableRawPointer?
        let qr = withUnsafeMutablePointer(to: &devPtr) { ptr in
            plugIn.pointee!.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID187), ptr)
        }
        guard qr == S_OK, let rawDev = devPtr else { return nil }
        return rawDev.assumingMemoryBound(to: UnsafeMutablePointer<IOUSBDeviceInterface187>.self)
    }

    private static func queryHubPerPortPower(service: io_service_t) -> Bool {
        guard let dev = openDeviceInterface(service: service) else { return false }
        defer { _ = dev.pointee.pointee.Release(dev) }
        var desc = [UInt8](repeating: 0, count: 16)
        let ret: IOReturn = desc.withUnsafeMutableBytes { buf in
            var req = IOUSBDevRequest(bmRequestType: 0xA0, bRequest: 0x06, wValue: 0x2900, wIndex: 0, wLength: 16, pData: buf.baseAddress, wLenDone: 0)
            return dev.pointee.pointee.DeviceRequest(dev, &req)
        }
        guard ret == kIOReturnSuccess, desc[1] == 0x29 else { return false }
        let chars = UInt16(desc[3]) | (UInt16(desc[4]) << 8)
        return (chars & 0x03) == 1
    }

    private static func queryHubPortCount(dev: UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>>, isSuperSpeed: Bool) -> UInt16 {
        var desc = [UInt8](repeating: 0, count: 16)
        let wValue: UInt16 = isSuperSpeed ? 0x2A00 : 0x2900
        let ret: IOReturn = desc.withUnsafeMutableBytes { buf in
            var req = IOUSBDevRequest(bmRequestType: 0xA0, bRequest: 0x06, wValue: wValue, wIndex: 0, wLength: 16, pData: buf.baseAddress, wLenDone: 0)
            return dev.pointee.pointee.DeviceRequest(dev, &req)
        }
        guard ret == kIOReturnSuccess else { return 0 }
        return UInt16(desc[2])
    }

    private static func sendPortFeature(_ dev: UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>>, set: Bool, feature: UInt16, port: UInt16) -> IOReturn {
        var req = IOUSBDevRequest(
            bmRequestType: 0x23,
            bRequest: set ? 0x03 : 0x01,
            wValue: feature,
            wIndex: port,
            wLength: 0,
            pData: nil,
            wLenDone: 0
        )
        return dev.pointee.pointee.DeviceRequest(dev, &req)
    }

    private static func readPortStatus(_ dev: UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>>, port: UInt16) -> (UInt16, UInt16) {
        var buf = [UInt8](repeating: 0, count: 4)
        _ = buf.withUnsafeMutableBytes { p in
            var req = IOUSBDevRequest(bmRequestType: 0xA3, bRequest: 0x00, wValue: 0, wIndex: port, wLength: 4, pData: p.baseAddress, wLenDone: 0)
            return dev.pointee.pointee.DeviceRequest(dev, &req)
        }
        return (UInt16(buf[0]) | (UInt16(buf[1]) << 8), UInt16(buf[2]) | (UInt16(buf[3]) << 8))
    }

    private static func inferPortNumber(deviceLocation: UInt32, hubLocation: UInt32) -> UInt16 {
        // In macOS locationIDs, each non-zero hex nibble encodes a hub tier port (e.g. 0x00102300 under 0x00102000 -> port 3)
        let diff = deviceLocation ^ hubLocation
        for shift in stride(from: 0, through: 20, by: 4) {
            let nibble = (diff >> shift) & 0xF
            if nibble != 0 {
                return UInt16(nibble)
            }
        }
        return 0
    }

    private static func registryIntProperty(_ entry: io_registry_entry_t, key: String) -> Int? {
        guard let cf = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              CFGetTypeID(cf) == CFNumberGetTypeID() else { return nil }
        var val: Int = 0
        CFNumberGetValue((cf as! CFNumber), .sInt64Type, &val)
        return val
    }

    private static func registryStringProperty(_ entry: io_registry_entry_t, key: String) -> String? {
        guard let cf = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              CFGetTypeID(cf) == CFStringGetTypeID() else { return nil }
        return cf as? String
    }

    private static func registryDataProperty(_ entry: io_registry_entry_t, key: String) -> [UInt8]? {
        guard let cf = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              CFGetTypeID(cf) == CFDataGetTypeID() else { return nil }
        let data = cf as! Data
        return Array(data)
    }
}
