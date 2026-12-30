import AppKit
import SwiftUI
import NotOverModels

struct GameInspectorView: View {
    @AppStorage("notover.advancedMode") private var advancedMode = false
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore
    let game: GameProfile
    @State private var showEnvPreview = false
    @State private var showBottleSettings = false
    @State private var showEditGame = false
    @State private var showExportRecipe = false
    @State private var copiedEnv = false
    @State private var gamePendingDeletion: GameProfile?

    private var isRunning: Bool {
        store.runningGameIds.contains(game.gameId)
    }

    private var isStopping: Bool {
        store.stoppingGameIds.contains(game.gameId)
    }

    private var bottle: BottleConfig? {
        store.bottles.first { $0.bottleId == game.bottleId }
    }

    private var exportedApps: [URL] {
        store.exportedAppURLs(for: game)
    }

    private var displaySummary: String {
        guard let bottle else { return "Default Bottle" }
        let mode = bottle.displayConfig.retinaMode ? "Retina" : "Standard"
        return "\(bottle.displayName) · \(mode) \(bottle.displayConfig.dpi) DPI · \(game.graphicsRoute.backend.shortDisplayName)"
    }

    private var topologySummary: String {
        switch game.graphicsRoute.backend {
        case .dxmtD3d11:
            return "D3D11 → DXMT → Metal 4"
        case .d9mtD3d9:
            return "D3D9 → D9MT → Metal"
        case .dxvkD3d9:
            return "D3D9/10/11 → DXVK → \(game.graphicsRoute.vulkanIcd.rawValue) → Metal"
        case .vkd3dProtonD3d12:
            return "D3D12 → vkd3d-proton → \(game.graphicsRoute.vulkanIcd.rawValue) → Metal"
        case .winevulkanPassthrough:
            return "Vulkan → \(game.graphicsRoute.vulkanIcd.rawValue) → Metal"
        case .zinkOpengl:
            return "OpenGL → Zink → \(game.graphicsRoute.vulkanIcd.rawValue) → Metal"
        case .wined3dVulkan:
            return "D3D → WineD3D → \(game.graphicsRoute.vulkanIcd.rawValue) → Metal"
        case .gdiSoftware:
            return "Win32 / GDI → OpenGL"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heroBanner
                if advancedMode {
                    qolSettingsSection
                    graphicsRoutingSection
                    benchmarkSection
                    technicalDetailsSection
                } else {
                    standardOverviewSection
                    qolSettingsSection
                }
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .toolbarTitleDisplayMode(.inline)
        .sheet(isPresented: $showBottleSettings) {
            BottleSettingsSheet(store: store, game: game)
        }
        .sheet(isPresented: $showEditGame) {
            EditGameSheet(store: store, game: game)
        }
        .sheet(isPresented: $showExportRecipe) {
            ExportRecipeSheet(store: store, game: game)
        }
        .gameDeleteConfirmation(game: $gamePendingDeletion, store: store) {
            dismiss()
        }
    }

    private var heroBanner: some View {
        ZStack(alignment: .bottomLeading) {
            GameArtworkBanner(
                game: game,
                cornerRadius: 18,
                iconSize: 80,
                showCenteredIcon: false
            )
            .frame(height: 196)
            .frame(maxWidth: .infinity)
            .overlay(
                LinearGradient(
                    colors: [
                        Color(nsColor: .windowBackgroundColor).opacity(0.05),
                        Color(nsColor: .controlBackgroundColor).opacity(0.88),
                        Color(nsColor: .controlBackgroundColor).opacity(0.98)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            )

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 18) {
                    GameIconView(game: game, size: 84)
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(game.title)
                                .font(.system(size: 24, weight: .bold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(game.title)

                            if isStopping {
                                StatusCapsule(title: "Stopping", color: .orange)
                            } else if isRunning {
                                StatusCapsule(title: "Playing", color: .green)
                            } else if game.latestBenchmark?.status == .verifiedGold {
                                StatusCapsule(title: "Verified", color: .green)
                            }
                        }

                        if advancedMode {
                            Text(displaySummary)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text(
                                isStopping
                                    ? "Stopping game..."
                                    : (isRunning
                                        ? "Currently playing"
                                        : (!exportedApps.isEmpty ? "Ready to play · Shortcut in Applications" : "Ready to play"))
                            )
                            .font(.callout)
                            .foregroundStyle(isStopping ? .orange : (isRunning ? .green : .secondary))
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 8) {
                        if isRunning || isStopping {
                            Button(role: .destructive) {
                                store.stopGame(game)
                            } label: {
                                if isStopping {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Shutting down...")
                                    }
                                    .padding(.horizontal, 6)
                                } else {
                                    Label(advancedMode ? "Stop & Reap" : "Stop", systemImage: "stop.fill")
                                        .padding(.horizontal, 6)
                                }
                            }
                            .controlSize(.large)
                            .buttonStyle(.borderedProminent)
                            .tint(isStopping ? .orange : .red)
                            .disabled(isStopping)
                            .help(isStopping ? "Shutting down the bottle and reaping Wine processes..." : "Terminate the game process group and cleanly shut down wineserver")
                        } else {
                            Button {
                                store.launchGame(game)
                            } label: {
                                Label("Play", systemImage: "play.fill")
                                    .font(.callout.weight(.semibold))
                                    .padding(.horizontal, 12)
                            }
                            .controlSize(.large)
                            .buttonStyle(.borderedProminent)
                            .disabled(store.engines.isEmpty)
                            .help("Launch \(game.title)")
                        }

                        Button {
                            showEditGame = true
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .disabled(isRunning)
                        .help("Customize title, game icon, executable path, and launch settings")

                        if advancedMode {
                            Button {
                                showBottleSettings = true
                            } label: {
                                Label("Bottle", systemImage: "slider.horizontal.3")
                            }
                            .disabled(isRunning)
                            .help("Configure Retina 2x / 192 DPI scaling, Engine Bundle, Windows version, sync mode, and verbs")
                        }

                        Menu {
                            Button {
                                showExportRecipe = true
                            } label: {
                                Label("Share / Export .notover...", systemImage: "square.and.arrow.up")
                            }
                            Divider()
                            Button {
                                store.exportAppShortcut(for: game)
                            } label: {
                                Label(
                                    exportedApps.isEmpty ? "Export .app Shortcut..." : "Re-export .app Shortcut...",
                                    systemImage: "arrow.up.forward.app"
                                )
                            }
                            if !exportedApps.isEmpty {
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting(exportedApps)
                                } label: {
                                    Label("Reveal .app Shortcut", systemImage: "folder")
                                }
                                Button(role: .destructive) {
                                    store.removeAppShortcuts(for: game)
                                } label: {
                                    Label("Remove .app Shortcut", systemImage: "trash.slash")
                                }
                            }
                        } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .help("Export a shareable .notover recipe/bundle or manage a standalone .app launcher")

                        Button(role: .destructive) {
                            gamePendingDeletion = game
                        } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel("Remove Game")
                        .help("Remove from library (keeping your bottle and files) or delete an unshared bottle")
                        .disabled(isRunning)
                    }
                    .fixedSize()
                }

                if advancedMode, let sample = store.liveTelemetry[game.gameId] {
                    HStack(spacing: 16) {
                        Label("PID \(sample.pid)", systemImage: "cpu")
                        Label(String(format: "Footprint %.1f MB", sample.physicalFootprintMb), systemImage: "memorychip")
                        Label(String(format: "Peak %.1f MB", sample.peakPhysicalFootprintMb), systemImage: "chart.line.uptrend.xyaxis")
                        Label(String(format: "%.0fs elapsed", sample.elapsedSeconds), systemImage: "clock")
                    }
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.green.opacity(0.12), in: Capsule())
                }
            }
            .padding(20)
        }
        .frame(height: 196)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isRunning ? Color.green.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: isRunning ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }

    private var standardOverviewSection: some View {
        HStack(alignment: .top, spacing: 16) {
            InspectorSurfaceCard(title: "Overview", systemImage: "gamecontroller.fill") {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("Game File")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Text(URL(fileURLWithPath: game.executablePath).lastPathComponent)
                                .fontWeight(.medium)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: game.executablePath)])
                            }
                            .controlSize(.small)
                        }
                    }

                    GridRow {
                        Text("Compatibility")
                            .foregroundStyle(.secondary)
                        Text(game.latestBenchmark?.status?.rawValue.capitalized ?? "Ready")
                            .foregroundStyle(game.latestBenchmark?.status == .verifiedGold ? .green : .primary)
                    }

                    GridRow {
                        Text("Platform")
                            .foregroundStyle(.secondary)
                        Text("Windows App on Apple Silicon")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            InspectorSurfaceCard(title: "Shortcuts & Sharing", systemImage: "square.and.arrow.up") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Applications Shortcut (.app)")
                                .font(.callout.weight(.medium))
                            Spacer()
                            StatusCapsule(
                                title: exportedApps.isEmpty ? "Not Created" : "Installed",
                                color: exportedApps.isEmpty ? .secondary : .green
                            )
                        }

                        if let firstApp = exportedApps.first {
                            Text(firstApp.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text("Launch directly from Finder, Spotlight, or Applications/Games.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            Button(exportedApps.isEmpty ? "Create .app Shortcut..." : "Re-export .app...") {
                                store.exportAppShortcut(for: game)
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)

                            if !exportedApps.isEmpty {
                                Button("Reveal") {
                                    NSWorkspace.shared.activateFileViewerSelecting(exportedApps)
                                }
                                .controlSize(.small)

                                Button("Remove .app", role: .destructive) {
                                    store.removeAppShortcuts(for: game)
                                }
                                .controlSize(.small)
                            }
                        }
                    }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share Setup (.notover)")
                                .font(.callout.weight(.medium))
                            Text("Bundle settings, icon, or installer recipe for friends.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Export .notover...") {
                            showExportRecipe = true
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var qolSettingsSection: some View {
        if let bottle {
            GameQoLSettingsCard(
                store: store,
                game: game,
                bottle: bottle,
                isRunning: isRunning
            )
        }
    }

    private var graphicsRoutingSection: some View {
        InspectorSurfaceCard(title: "Graphics Translation & Display", systemImage: "sparkles.tv") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(topologySummary)
                        .font(.caption.monospaced().weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)

                    Spacer()

                    Text(game.graphicsRoute.selectionMode == .autoFromPe ? "Auto (PE Detected)" : "Manual Override")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if game.graphicsRoute.selectionMode == .manualOverride {
                        Button("Reset to Auto") {
                            var updated = game
                            updated.graphicsRoute.selectionMode = .autoFromPe
                            Task { await store.updateGame(updated) }
                        }
                        .controlSize(.small)
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        backendPicker
                            .frame(minWidth: 220, maxWidth: 320)
                        vulkanIcdPicker
                            .frame(minWidth: 160, maxWidth: 210)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        backendPicker
                            .frame(maxWidth: 320)
                        vulkanIcdPicker
                            .frame(maxWidth: 240)
                    }
                }

                if game.graphicsRoute.backend == .dxmtD3d11 {
                    HStack(spacing: 12) {
                        Text("MetalFX Spatial Scale")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(String(format: "%.2fx", game.graphicsRoute.metalFxSpatialScale))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        Slider(
                            value: Binding(
                                get: { game.graphicsRoute.metalFxSpatialScale },
                                set: { newScale in
                                    var updated = game
                                    updated.graphicsRoute.metalFxSpatialScale = newScale
                                    Task { await store.updateGame(updated) }
                                }
                            ),
                            in: 1.0...2.0,
                            step: 0.25
                        )
                        .frame(maxWidth: 220)
                        .help("Enable DXMT MetalFX spatial upscaling (1.0x disables scaling)")
                        Spacer()
                        Button("Adjust Retina / DPI...") {
                            showBottleSettings = true
                        }
                        .controlSize(.small)
                        .disabled(isRunning)
                    }
                } else {
                    HStack {
                        Spacer()
                        Button("Adjust Retina / DPI...") {
                            showBottleSettings = true
                        }
                        .controlSize(.small)
                        .disabled(isRunning)
                    }
                }
            }
        }
    }

    private var backendPicker: some View {
        Picker(
            "Backend",
            selection: Binding(
                get: { game.graphicsRoute.backend },
                set: { newBackend in
                    var updated = game
                    updated.graphicsRoute.selectionMode = .manualOverride
                    updated.graphicsRoute.backend = newBackend
                    if newBackend == .dxmtD3d11 || newBackend == .d9mtD3d9 || newBackend == .gdiSoftware {
                        updated.graphicsRoute.vulkanIcd = .none
                    } else if updated.graphicsRoute.vulkanIcd == .none {
                        updated.graphicsRoute.vulkanIcd = .kosmickrisp
                    }
                    Task { await store.updateGame(updated) }
                }
            )
        ) {
            ForEach(GraphicsBackend.allCases, id: \.self) { backend in
                Text(backend.displayLabel).tag(backend)
            }
        }
        .help("Choose the Direct3D/OpenGL/Vulkan translation backend")
    }

    private var vulkanIcdPicker: some View {
        Picker(
            "Vulkan ICD",
            selection: Binding(
                get: { game.graphicsRoute.vulkanIcd },
                set: { newIcd in
                    var updated = game
                    updated.graphicsRoute.selectionMode = .manualOverride
                    updated.graphicsRoute.vulkanIcd = newIcd
                    Task { await store.updateGame(updated) }
                }
            )
        ) {
            ForEach(VulkanICDChoice.allCases, id: \.self) { icd in
                Text(icd.rawValue).tag(icd)
            }
        }
        .help("Select the Vulkan-on-Metal ICD driver")
    }

    private var metalHudToggle: some View {
        Toggle(
            "Metal HUD",
            isOn: Binding(
                get: { game.graphicsRoute.metalHudEnabled },
                set: { enabled in
                    var updated = game
                    updated.graphicsRoute.metalHudEnabled = enabled
                    Task { await store.updateGame(updated) }
                }
            )
        )
        .help("Overlay Apple's native Metal Performance HUD on the game window")
    }

    private var benchmarkSection: some View {
        InspectorSurfaceCard(title: "Performance & Telemetry", systemImage: "gauge.with.dots.needle.67percent") {
            if let bench = game.latestBenchmark {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 145, maximum: 200), spacing: 12, alignment: .leading)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    StatTile(
                        icon: "checkmark.seal",
                        label: "Verdict",
                        value: bench.status?.rawValue ?? "untested"
                    )
                    StatTile(
                        icon: "clock",
                        label: "Run Duration",
                        value: bench.coldLaunchMs.map { "\($0) ms" } ?? "—"
                    )
                    if let fps = bench.steadyStateFps {
                        StatTile(
                            icon: "speedometer",
                            label: "Steady FPS",
                            value: String(format: "%.1f", fps)
                        )
                    }
                    StatTile(
                        icon: "memorychip",
                        label: "Peak Unified RAM",
                        value: bench.peakRssMb.map { String(format: "%.1f MB", $0) } ?? "—"
                    )
                    StatTile(
                        icon: "leaf",
                        label: "Zero-Orphan Reap",
                        value: bench.cleanShutdownVerified.map { $0 ? "Passed" : "Failed" } ?? "—"
                    )
                }
            } else {
                Text("No run recorded yet. Launch the game to capture unified-memory and process reaper telemetry.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var technicalDetailsSection: some View {
        InspectorSurfaceCard(title: "Technical Telemetry & Launch Environment", systemImage: "terminal") {
            DisclosureGroup(isExpanded: $showEnvPreview) {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                        GridRow {
                            Text("Executable Path")
                                .foregroundStyle(.secondary)
                            Text(game.executablePath)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                                .help(game.executablePath)
                        }
                        GridRow {
                            Text("PE Architecture")
                                .foregroundStyle(.secondary)
                            Text("\(game.peMetadata.machine.rawValue) (\(game.peMetadata.is64Bit ? "64-bit" : "32-bit")) · Rung \(game.ladderRung)")
                                .font(.caption.monospaced())
                        }
                        GridRow {
                            Text("Subsystem")
                                .foregroundStyle(.secondary)
                            Text("\(game.peMetadata.subsystem.rawValue) · \(game.peMetadata.sectionAlignmentBytes) B align")
                                .font(.caption.monospaced())
                        }
                        GridRow {
                            Text("Graphics APIs")
                                .foregroundStyle(.secondary)
                            WrapPillRow(items: game.peMetadata.importedGraphicsApis.map(\.rawValue), color: .accentColor)
                        }
                        GridRow {
                            Text("Runtime Tags")
                                .foregroundStyle(.secondary)
                            WrapPillRow(items: game.peMetadata.detectedRuntimeTags.map(\.rawValue), color: .secondary)
                        }
                    }

                    if game.peMetadata.detectedRuntimeTags.contains(.steamstubDrm) {
                        Text("Executable contains a Valve .bind section (exits 53 without active Steam). Install 'steam_client' in Bottle Settings to launch via Steam.")
                            .font(.caption.monospaced())
                            .foregroundStyle(.orange)
                    }

                    if let plan = store.synthesizePreviewPlan(for: game) {
                        let envBlock = ([
                            plan.arguments.isEmpty ? nil : "ARGS=\(plan.arguments.joined(separator: " "))"
                        ].compactMap { $0 } + plan.environment.keys.sorted().map { "\($0)=\(plan.environment[$0] ?? "")" })
                            .joined(separator: "\n")

                        VStack(alignment: .trailing, spacing: 6) {
                            Button(copiedEnv ? "Copied" : "Copy Env") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(envBlock, forType: .string)
                                copiedEnv = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedEnv = false
                                }
                            }
                            .controlSize(.mini)

                            ScrollView {
                                Text(envBlock)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.9))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 170)
                        }
                        .padding(12)
                        .background(Color(red: 0.05, green: 0.06, blue: 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        Text("Assigned Engine or Bottle unavailable.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
            } label: {
                Text(showEnvPreview ? "Hide Launch Environment & PE Headers" : "Inspect Launch Environment & PE Headers")
                    .font(.callout.weight(.medium))
            }
        }
    }
}

private struct InspectorSurfaceCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }
}

private struct StatTile: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.title3.monospacedDigit().bold())
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct StatusCapsule: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
            .fixedSize()
    }
}

private struct WrapPillRow: View {
    let items: [String]
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            if items.isEmpty {
                Text("none")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items, id: \.self) { item in
                    Text(item)
                        .font(.caption2.monospaced().weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.12), in: Capsule())
                        .foregroundStyle(color)
                }
            }
        }
    }
}
