import SwiftUI
import NotOverModels

/// Quality-of-Life settings card shown in Game Details for both Standard and Advanced modes.
struct GameQoLSettingsCard: View {
    @Bindable var store: AppStore
    let game: GameProfile
    let bottle: BottleConfig
    let isRunning: Bool

    @State private var draftSensitivity: Double?
    @State private var showMoreOptions = false
    @State private var editedWhileRunning = false

    private var qol: BottleQoLConfig {
        bottle.qolConfig
    }

    private var effectiveSensitivity: Double {
        draftSensitivity ?? qol.clampedMouseSensitivity
    }

    private var otherGamesSharingBottle: Int {
        store.otherGamesCount(sharingBottleWith: game)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Label("QoL Settings", systemImage: "slider.horizontal.2.square.on.square")
                    .font(.headline)

                Spacer()

                if isRunning && editedWhileRunning {
                    Text("Saved — applies on next launch")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if otherGamesSharingBottle > 0 {
                    Text("Shared bottle (\(bottle.displayName))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Display and input settings apply to all \(otherGamesSharingBottle + 1) entries in '\(bottle.displayName)'.")
                }
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                // MARK: Mouse Sensitivity & Capture
                GridRow {
                    Text("Mouse")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Slider(
                                value: Binding(
                                    get: { effectiveSensitivity },
                                    set: { draftSensitivity = $0 }
                                ),
                                in: 0.2...3.0,
                                step: 0.05,
                                onEditingChanged: { editing in
                                    guard !editing, let committed = draftSensitivity else { return }
                                    draftSensitivity = nil
                                    commitSensitivity(committed)
                                }
                            )
                            .frame(maxWidth: 260)
                            .help("Scale per-bottle mouse movement inside Wine without changing macOS cursor speed")

                            Text(String(format: "%.2fx", effectiveSensitivity))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                                .frame(minWidth: 52)

                            if abs(effectiveSensitivity - 1.0) > 0.01 {
                                Button("Reset") {
                                    draftSensitivity = nil
                                    commitSensitivity(1.0)
                                }
                                .controlSize(.small)
                            }
                        }

                        HStack(spacing: 18) {
                            Toggle("Captured camera only", isOn: qolBinding(\.mouseSensitivityCapturedOnly))
                                .help("Scale sensitivity only when a 3D game captures or hides the cursor, keeping menus at 1:1 speed")

                            Toggle("Linear mouse (no acceleration)", isOn: qolBinding(\.disableMouseAcceleration))
                                .help("Disable Wine's 2x threshold pointer acceleration jump (sets MouseSpeed=0)")
                        }
                        .font(.callout)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // MARK: Monitor & Window Mode
                GridRow {
                    Text("Display & Monitors")
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 10) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) {
                                monitorPicker
                                    .frame(maxWidth: 280)
                                windowModePicker
                                    .frame(maxWidth: 260)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                monitorPicker
                                    .frame(maxWidth: 320)
                                windowModePicker
                                    .frame(maxWidth: 320)
                            }
                        }

                        HStack(spacing: 18) {
                            Toggle("Allow moving between monitors", isOn: qolBinding(\.allowWindowDraggingAcrossMonitors))
                                .help("Unlock borderless and fullscreen dragging via ⌥⌘+Drag or Window → Move to Next Display (⌘⌥⌃M)")

                            Toggle("Retina HiDPI (2x)", isOn: retinaBinding)
                                .help("Render crisp native 2x Retina pixels (192 DPI) instead of scaled 1x (96 DPI)")
                        }
                        .font(.callout)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // MARK: Performance & HUD
                GridRow {
                    Text("HUD & Frame Rate")
                        .foregroundStyle(.secondary)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) {
                            metalHudToggle
                            fpsCapPicker
                                .frame(maxWidth: 220)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            metalHudToggle
                            fpsCapPicker
                                .frame(maxWidth: 240)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .onChange(of: isRunning) { _, running in
                if !running {
                    editedWhileRunning = false
                }
            }

            DisclosureGroup("More Display, Keyboard & System Options", isExpanded: $showMoreOptions) {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 250, maximum: 420), alignment: .leading)],
                        alignment: .leading,
                        spacing: 10
                    ) {
                        Toggle("Don't float over other apps on Cmd-Tab", isOn: qolBinding(\.preventFloatingWhenInactive))
                            .help("Prevent topmost/fullscreen Wine windows from covering macOS apps when switching windows")

                        Toggle("Force SDR color (XDR displays)", isOn: qolBinding(\.forceSdr))
                            .help("Clamp DXMT swapchains to SDR to avoid washed-out or blown-out HDR colors")

                        Toggle("Enable VSync", isOn: qolBinding(\.allowVerticalSync))
                            .help("Synchronize Wine frame presentation with the display refresh rate")

                        Toggle("Mac keyboard shortcuts (⌘=Ctrl, ⌥=Alt)", isOn: qolBinding(\.macKeyboardShortcuts))
                            .help("Map Command keys to Windows Ctrl and Option keys to Alt inside this bottle")

                        Toggle("Keep display awake while playing", isOn: qolBinding(\.keepDisplayAwake))
                            .help("Prevent macOS display idle sleep during long controller or cutscene sessions")
                    }
                    .font(.callout)
                }
                .padding(.top, 8)
            }
            .font(.callout.weight(.medium))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }

    // MARK: - Subviews

    private var metalHudToggle: some View {
        Toggle(
            "Metal Performance HUD",
            isOn: Binding(
                get: { game.graphicsRoute.metalHudEnabled },
                set: { enabled in
                    var updated = game
                    updated.graphicsRoute.metalHudEnabled = enabled
                    if isRunning { editedWhileRunning = true }
                    Task { await store.updateGame(updated) }
                }
            )
        )
        .font(.callout)
        .help("Overlay Apple's native Metal FPS, frame-time, and GPU memory HUD on the game window")
    }

    private var fpsCapPicker: some View {
        Picker("Frame Rate Cap", selection: fpsCapBinding) {
            Text("Unlimited").tag(0)
            Text("30 FPS").tag(30)
            Text("60 FPS").tag(60)
            Text("90 FPS").tag(90)
            Text("120 FPS").tag(120)
        }
        .help("Limit DXMT / DXVK swapchain frame rate to steady frame pacing and reduce heat")
    }

    private var monitorPicker: some View {
        let displays = store.connectedDisplays()
        return Picker("Launch Monitor", selection: monitorSelectionBinding(displays: displays)) {
            Text("Follow NotOver / Cursor").tag(MonitorChoice.followLaunch)
            Text("macOS Primary Display").tag(MonitorChoice.macosPrimary)
            if !displays.isEmpty {
                Divider()
                ForEach(displays, id: \.id) { display in
                    Text(display.name).tag(MonitorChoice.specific(display.id))
                }
            }
        }
        .help("Choose which display receives fullscreen and initial windows on multi-monitor setups")
    }

    private var windowModePicker: some View {
        let choices = WindowModeChoice.allStandard(current: bottle)
        return Picker("Window Mode", selection: windowModeBinding) {
            ForEach(choices, id: \.self) { choice in
                Text(choice.label).tag(choice)
            }
        }
        .help("Use App Default, exclusive display capture for fullscreen, or a contained Wine Virtual Desktop")
    }

    // MARK: - Bindings & Persistence

    private func applyUpdatedBottle(_ updated: BottleConfig, syncRegistry: Bool) {
        if isRunning {
            editedWhileRunning = true
        }
        // Avoid spawning regedit against an active wineserver while the game is running;
        // bottle.json updates immediately and syncs cleanly on next launch.
        store.saveAndApplyBottleConfig(updated, syncRegistry: syncRegistry && !isRunning)
    }

    private func commitSensitivity(_ newValue: Double) {
        let clamped = min(3.0, max(0.2, (newValue * 20).rounded() / 20))
        var updated = bottle
        updated.qolConfig.mouseSensitivity = clamped
        applyUpdatedBottle(updated, syncRegistry: true)
    }

    private func qolBinding<T: Equatable>(_ keyPath: WritableKeyPath<BottleQoLConfig, T>) -> Binding<T> {
        Binding(
            get: { bottle.qolConfig[keyPath: keyPath] },
            set: { newValue in
                let oldQoL = bottle.qolConfig
                var updated = bottle
                updated.qolConfig[keyPath: keyPath] = newValue
                let needsReg = updated.qolConfig.registryKeysDiffer(from: oldQoL)
                applyUpdatedBottle(updated, syncRegistry: needsReg)
            }
        )
    }

    private var fpsCapBinding: Binding<Int> {
        Binding(
            get: { qol.preferredMaxFps ?? 0 },
            set: { newFps in
                var updated = bottle
                updated.qolConfig.preferredMaxFps = newFps > 0 ? newFps : nil
                applyUpdatedBottle(updated, syncRegistry: false)
            }
        )
    }

    private var retinaBinding: Binding<Bool> {
        Binding(
            get: { bottle.displayConfig.retinaMode },
            set: { enabled in
                var updated = bottle
                updated.displayConfig.retinaMode = enabled
                updated.displayConfig.dpi = enabled ? max(192, bottle.displayConfig.dpi) : 96
                applyUpdatedBottle(updated, syncRegistry: true)
            }
        )
    }

    private func monitorSelectionBinding(displays: [(id: UInt32, name: String)]) -> Binding<MonitorChoice> {
        Binding(
            get: {
                switch qol.displayMonitorPreference {
                case .followLaunchMonitor:
                    return .followLaunch
                case .macosPrimary:
                    return .macosPrimary
                case .specific:
                    if let id = qol.preferredDisplayId, displays.contains(where: { $0.id == id }) {
                        return .specific(id)
                    }
                    return .followLaunch
                }
            },
            set: { choice in
                let oldQoL = bottle.qolConfig
                var updated = bottle
                switch choice {
                case .followLaunch:
                    updated.qolConfig.displayMonitorPreference = .followLaunchMonitor
                case .macosPrimary:
                    updated.qolConfig.displayMonitorPreference = .macosPrimary
                case .specific(let displayId):
                    updated.qolConfig.displayMonitorPreference = .specific
                    updated.qolConfig.preferredDisplayId = displayId
                }
                let needsReg = updated.qolConfig.registryKeysDiffer(from: oldQoL)
                applyUpdatedBottle(updated, syncRegistry: needsReg)
            }
        )
    }

    private var windowModeBinding: Binding<WindowModeChoice> {
        Binding(
            get: { WindowModeChoice.current(for: bottle) },
            set: { choice in
                var updated = bottle
                switch choice {
                case .appDefault:
                    updated.displayConfig.virtualDesktop = VirtualDesktopSpec(enabled: false)
                    updated.qolConfig.captureDisplaysForFullscreen = false
                case .exclusiveFullscreen:
                    updated.displayConfig.virtualDesktop = VirtualDesktopSpec(enabled: false)
                    updated.qolConfig.captureDisplaysForFullscreen = true
                case .desktop720p:
                    updated.displayConfig.virtualDesktop = VirtualDesktopSpec(enabled: true, width: 1280, height: 720)
                    updated.qolConfig.captureDisplaysForFullscreen = false
                case .desktop900p:
                    updated.displayConfig.virtualDesktop = VirtualDesktopSpec(enabled: true, width: 1600, height: 900)
                    updated.qolConfig.captureDisplaysForFullscreen = false
                case .desktop1080p:
                    updated.displayConfig.virtualDesktop = VirtualDesktopSpec(enabled: true, width: 1920, height: 1080)
                    updated.qolConfig.captureDisplaysForFullscreen = false
                case .customDesktop(let width, let height):
                    updated.displayConfig.virtualDesktop = VirtualDesktopSpec(enabled: true, width: width, height: height)
                }
                applyUpdatedBottle(updated, syncRegistry: true)
            }
        )
    }
}

private enum MonitorChoice: Hashable {
    case followLaunch
    case macosPrimary
    case specific(UInt32)
}

private enum WindowModeChoice: Hashable {
    case appDefault
    case exclusiveFullscreen
    case desktop720p
    case desktop900p
    case desktop1080p
    case customDesktop(Int, Int)

    var label: String {
        switch self {
        case .appDefault: return "App Default"
        case .exclusiveFullscreen: return "Fullscreen (Capture Display)"
        case .desktop720p: return "Virtual Desktop (1280×720)"
        case .desktop900p: return "Virtual Desktop (1600×900)"
        case .desktop1080p: return "Virtual Desktop (1920×1080)"
        case .customDesktop(let w, let h): return "Virtual Desktop (\(w)×\(h))"
        }
    }

    static func current(for bottle: BottleConfig) -> WindowModeChoice {
        let vd = bottle.displayConfig.virtualDesktop
        if vd.enabled, let w = vd.width, let h = vd.height {
            switch (w, h) {
            case (1280, 720): return .desktop720p
            case (1600, 900): return .desktop900p
            case (1920, 1080): return .desktop1080p
            default: return .customDesktop(w, h)
            }
        }
        return bottle.qolConfig.captureDisplaysForFullscreen ? .exclusiveFullscreen : .appDefault
    }

    static func allStandard(current bottle: BottleConfig) -> [WindowModeChoice] {
        var list: [WindowModeChoice] = [
            .appDefault,
            .exclusiveFullscreen,
            .desktop720p,
            .desktop900p,
            .desktop1080p
        ]
        let cur = current(for: bottle)
        if case .customDesktop = cur {
            list.append(cur)
        }
        return list
    }
}
