import AppKit
import SMP4000Driver
import SwiftUI

// MARK: - App Delegate (Lifecycle & Floating HUD)

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = SpeechMikeAirController()
    let hudController = FloatingHUDController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        controller.start()
        hudController.bind(to: controller)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hudController.hide()
        controller.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running smoothly in the Menu Bar when the main window is closed!
        false
    }
}

// MARK: - Floating Dictation HUD (Non-Activating Overlay Panel)

@MainActor
final class FloatingHUDController {
    private var panel: NSPanel?
    private var observationTask: Task<Void, Never>?

    func bind(to controller: SpeechMikeAirController) {
        observationTask?.cancel()
        observationTask = Task { @MainActor [weak self, weak controller] in
            guard let self, let controller else { return }
            for await isDictating in controller.dictationService.$isDictating.values {
                if isDictating && controller.config.dictation.showFloatingHUD {
                    self.show(controller: controller)
                } else {
                    self.hide()
                }
            }
        }
    }

    func show(controller: SpeechMikeAirController) {
        if panel == nil {
            let content = FloatingDictationHUDView(controller: controller)
            let hosting = NSHostingView(rootView: content)
            hosting.frame = NSRect(x: 0, y: 0, width: 380, height: 76)

            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 76),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.contentView = hosting
            self.panel = p
        }

        if let screen = NSScreen.main, let panel {
            let x = screen.visibleFrame.midX - panel.frame.width / 2
            let y = screen.visibleFrame.minY + 42
            panel.setFrameOrigin(NSPoint(x: x, y: y))
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

struct FloatingDictationHUDView: View {
    @ObservedObject var controller: SpeechMikeAirController
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.red.opacity(0.28))
                    .frame(width: 34, height: 34)
                    .scaleEffect(pulse ? 1.25 : 0.92)
                    .animation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true), value: pulse)
                Circle()
                    .fill(Color.red)
                    .frame(width: 14, height: 14)
            }
            .onAppear { pulse = true }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(controller.dictationService.statusLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("SMP4000")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.18), in: Capsule())
                        .foregroundStyle(.red)
                }

                let preview = controller.dictationService.liveTranscript.isEmpty
                    ? "Speak into your SpeechMike Premium Air…"
                    : controller.dictationService.liveTranscript
                Text(preview)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.head)

                if controller.config.dictation.backend == .appleSpeechOnDevice {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.2))
                            Capsule()
                                .fill(Color.red)
                                .frame(width: max(4, geo.size.width * CGFloat(controller.dictationService.liveAudioLevel)))
                                .animation(.linear(duration: 0.06), value: controller.dictationService.liveAudioLevel)
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 380)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.red.opacity(0.45), lineWidth: 1)
        )
    }
}

// MARK: - Main SwiftUI App

@main
struct SpeechMikeAirApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("SpeechMike Air Control", id: "main") {
            MainControlCenterView(controller: appDelegate.controller)
                .frame(minWidth: 920, minHeight: 600)
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarContentView(controller: appDelegate.controller)
        } label: {
            MenuBarStatusLabel(controller: appDelegate.controller)
        }
    }
}

struct MenuBarStatusLabel: View {
    @ObservedObject var controller: SpeechMikeAirController

    var body: some View {
        let icon: String = {
            if !controller.deviceManager.isConnected { return "mic.badge.xmark" }
            if controller.dictationService.isDictating { return "record.circle.fill" }
            if controller.audioEngine.state.inputMuted { return "mic.slash.fill" }
            return "mic.fill"
        }()

        Image(systemName: icon)
            .symbolRenderingMode(.hierarchical)
    }
}

struct MenuBarContentView: View {
    @ObservedObject var controller: SpeechMikeAirController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let dm = controller.deviceManager
        let audio = controller.audioEngine

        if dm.isConnected {
            Text(dm.identity?.model.displayName ?? "Philips SMP4000 Connected")
                .font(.headline)
            if let serial = dm.identity?.serialNumber {
                Text("Serial #\(serial) · \(dm.eventMode.displayName)")
                    .font(.caption)
            }
            if dm.motionState != .unknown {
                Text("Position: \(dm.motionState.displayName)")
            }
        } else {
            Text("SpeechMike Disconnected")
        }

        Divider()

        Button(controller.dictationService.isDictating ? "Stop Dictation" : "Start Dictation") {
            controller.dictationService.toggleDictation(config: controller.config.dictation)
        }
        .keyboardShortcut("d", modifiers: [.command, .shift])

        Button(audio.state.inputMuted ? "Unmute SpeechMike Mic" : "Mute SpeechMike Mic") {
            _ = audio.toggleInputMute()
            controller.syncStatusLEDs()
        }

        Button("Set SpeechMike as Default Mic") {
            _ = audio.setSpeechMikeAsDefaultInput()
        }
        .disabled(audio.state.inputEndpoint == nil || audio.state.isDefaultInput)

        Divider()

        Menu("Profile: \(controller.activeProfile.name)") {
            ForEach(controller.config.profiles) { profile in
                Button {
                    controller.config.activeGlobalProfileID = profile.id
                } label: {
                    if profile.id == controller.activeProfile.id {
                        Label(profile.name, systemImage: "checkmark")
                    } else {
                        Text(profile.name)
                    }
                }
            }
        }

        Menu("Hardware LEDs") {
            ForEach(SMP4000LEDPreset.allCases) { preset in
                Button(preset.displayName) {
                    dm.applyLEDPreset(preset)
                }
            }
        }
        .disabled(!dm.isConnected)

        Menu("Event Mode: \(dm.eventMode.displayName)") {
            ForEach(SMP4000EventMode.allCases) { mode in
                Button {
                    Task { await dm.setEventMode(mode) }
                } label: {
                    if mode == dm.eventMode {
                        Label(mode.displayName, systemImage: "checkmark")
                    } else {
                        Text(mode.displayName)
                    }
                }
            }
        }
        .disabled(!dm.isConnected)

        Divider()

        Button("Open Control Center…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut(",", modifiers: .command)

        Button("Quit SpeechMike Air") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }
}

// MARK: - Navigation Shell

enum SidebarTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case remapper = "Buttons & Profiles"
    case dictation = "Dictation Studio"
    case audioLEDs = "Audio & LEDs"
    case inspector = "HID Inspector"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "mic.and.signal.meter"
        case .remapper: return "keyboard.badge.ellipsis"
        case .dictation: return "waveform.badge.mic"
        case .audioLEDs: return "slider.horizontal.3"
        case .inspector: return "cpu"
        }
    }
}

struct MainControlCenterView: View {
    @ObservedObject var controller: SpeechMikeAirController
    @State private var selectedTab: SidebarTab = .overview
    @State private var highlightedButtonForRemap: SMP4000Button?

    var body: some View {
        NavigationSplitView {
            List(SidebarTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                SidebarHardwarePill(controller: controller)
                    .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 250)
        } detail: {
            Group {
                switch selectedTab {
                case .overview:
                    OverviewView(controller: controller) { button in
                        highlightedButtonForRemap = button
                        selectedTab = .remapper
                    }
                case .remapper:
                    RemapperView(controller: controller, initialSelectedButton: highlightedButtonForRemap)
                case .dictation:
                    DictationView(controller: controller)
                case .audioLEDs:
                    AudioLEDView(controller: controller)
                case .inspector:
                    InspectorView(controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .navigationTitle("SpeechMike Air · \(selectedTab.rawValue)")
    }
}

struct SidebarHardwarePill: View {
    @ObservedObject var controller: SpeechMikeAirController

    var body: some View {
        let dm = controller.deviceManager
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(dm.isConnected ? Color.green : Color.orange)
                    .frame(width: 9, height: 9)
                Text(dm.isConnected ? "SMP4000 Online" : "Waiting for USB")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            if dm.isConnected {
                Text(dm.identity?.serialNumber.map { "S/N #\($0) · \(dm.eventMode.cliName.uppercased())" } ?? dm.eventMode.displayName)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if controller.dictationService.isDictating {
                Label("Dictating Live", systemImage: "record.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red)
            } else if controller.audioEngine.state.inputMuted {
                Label("Mic Muted", systemImage: "mic.slash.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
