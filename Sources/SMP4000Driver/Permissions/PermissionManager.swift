import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import Speech

public struct SystemPermissionStatus: Equatable, Sendable {
    public var hidVendorAccess: Bool = true // 0xFFA0 does not require Input Monitoring TCC on macOS
    public var accessibilityGranted: Bool = false
    public var microphoneStatus: String = "Not Determined"
    public var microphoneGranted: Bool = false
    public var speechStatus: String = "Not Determined"
    public var speechGranted: Bool = false
}

@MainActor
public final class PermissionManager: ObservableObject {
    @Published public private(set) var status = SystemPermissionStatus()

    public init() {
        refresh()
    }

    public func refresh() {
        var next = SystemPermissionStatus()
        next.hidVendorAccess = true
        next.accessibilityGranted = AXIsProcessTrusted() || CGPreflightPostEventAccess()

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            next.microphoneGranted = true
            next.microphoneStatus = "Granted"
        case .denied:
            next.microphoneGranted = false
            next.microphoneStatus = "Denied"
        case .restricted:
            next.microphoneGranted = false
            next.microphoneStatus = "Restricted"
        case .notDetermined:
            next.microphoneGranted = false
            next.microphoneStatus = "Not Requested"
        @unknown default:
            next.microphoneGranted = false
            next.microphoneStatus = "Unknown"
        }

        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            next.speechGranted = true
            next.speechStatus = "Granted"
        case .denied:
            next.speechGranted = false
            next.speechStatus = "Denied"
        case .restricted:
            next.speechGranted = false
            next.speechStatus = "Restricted"
        case .notDetermined:
            next.speechGranted = false
            next.speechStatus = "Not Requested"
        @unknown default:
            next.speechGranted = false
            next.speechStatus = "Unknown"
        }

        status = next
    }

    public func requestAccessibilityPrompt() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refresh()
        }
    }

    public func requestMicrophonePermission() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    public func requestSpeechPermission() {
        SFSpeechRecognizer.requestAuthorization { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    public func openSystemSettings(pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
