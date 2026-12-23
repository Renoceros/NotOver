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

    private var displaySummary: String {
        guard let bottle else { return "Default Bottle" }
        let mode = bottle.displayConfig.retinaMode ? "Retina" : "Standard"
        return "\(bottle.displayName) · \(mode) \(bottle.displayConfig.dpi) DPI"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                heroCard
                if advancedMode {
                    graphicsRoutingSection
                    benchmarkSection
                    technicalDetailsSection
                } else {
                    standardOverviewSection
                }
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(game.title)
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

    private var heroCard: some View {
        HStack(alignment: .center, spacing: 18) {
            GameIconView(game: game, size: 76)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(game.title)
                        .font(.title2.bold())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(game.title)

                    if isStopping {
                        Text("Stopping")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                            .fixedSize()
                    } else if isRunning {
                        Text("Running")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.green.opacity(0.18), in: Capsule())
                            .foregroundStyle(.green)
                            .fixedSize()
                    }
                }

                if advancedMode {
                    Text(displaySummary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let sample = store.liveTelemetry[game.gameId] {
                        Text(
                            String(
                                format: "PID %d · Footprint %.1f MB (Peak %.1f MB) · %.0fs",
                                sample.pid,
                                sample.physicalFootprintMb,
                                sample.peakPhysicalFootprintMb,
                                sample.elapsedSeconds
                            )
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    } else {
                        Text(game.graphicsRoute.backend.displayLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                } else {
                    Text(isStopping ? "Stopping game..." : (isRunning ? "Currently running" : "Ready to play"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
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
                            Label("Stop & Reap", systemImage: "stop.fill")
                                .padding(.horizontal, 6)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isStopping ? .orange : .red)
                    .disabled(isStopping)
                    .help(isStopping ? "Shutting down the bottle and reaping Wine processes..." : "Terminate the game process group and cleanly shut down wineserver with zero orphan processes")
                } else {
                    Button {
                        store.launchGame(game)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.engines.isEmpty)
                    .help("Launch this Windows game in its isolated APFS bottle using the configured graphics backend")
                }

                Button {
                    showEditGame = true
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .disabled(isRunning)
                .help("Customize title, game icon, executable path, launch arguments, and environment overrides")

                if advancedMode {
                    Button {
                        showBottleSettings = true
                    } label: {
                        Label("Display & Bottle", systemImage: "slider.horizontal.3")
                    }
                    .disabled(isRunning)
                    .help("Configure this game's APFS bottle: Retina 2x / 192 DPI scaling, Engine Bundle, Windows version, sync mode, and dependency verbs")
                }

                Menu {
                    Button {
                        showExportRecipe = true
                    } label: {
                        Label("Share / Export .notover...", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        store.exportAppShortcut(for: game)
                    } label: {
                        Label("Export .app Shortcut...", systemImage: "arrow.up.forward.app")
                    }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .help("Export a shareable .notover recipe/bundle for friends, or create a Spotlight .app launcher")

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
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
        )
    }

    private var standardOverviewSection: some View {
        GroupBox("Game Information") {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    Text("Executable:")
                        .foregroundStyle(.secondary)
                    Text(URL(fileURLWithPath: game.executablePath).lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let bench = game.latestBenchmark, let status = bench.status {
                    GridRow {
                        Text("Compatibility:")
                            .foregroundStyle(.secondary)
                        Text(status.rawValue)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    private var graphicsRoutingSection: some View {
        GroupBox("Graphics Translation & Display") {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        backendPicker
                            .frame(minWidth: 220, maxWidth: 320)
                        vulkanIcdPicker
                            .frame(minWidth: 160, maxWidth: 210)
                        metalHudToggle
                            .fixedSize()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 16) {
                            backendPicker
                                .frame(maxWidth: 320)
                            metalHudToggle
                                .fixedSize()
                        }
                        vulkanIcdPicker
                            .frame(maxWidth: 240)
                    }
                }

                if game.graphicsRoute.backend == .dxmtD3d11 {
                    HStack(spacing: 12) {
                        Text(String(format: "MetalFX Spatial Scale: %.2fx", game.graphicsRoute.metalFxSpatialScale))
                            .font(.caption.monospaced())
                            .frame(width: 220, alignment: .leading)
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
                        .help("Enable DXMT MetalFX spatial upscaling (1.0x disables scaling; higher values upscale lower-resolution frames)")
                    }
                }

                HStack {
                    Text("Routing Mode: \(game.graphicsRoute.selectionMode == .autoFromPe ? "Automatic (PE Detected)" : "Manual Override")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Adjust Retina / DPI...") {
                        showBottleSettings = true
                    }
                    .controlSize(.small)
                    .disabled(isRunning)
                    .help("Open Display & Bottle settings to toggle Retina Mode and LogPixels DPI (192 DPI for native 2x sharpness)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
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
        .help("Choose the Direct3D/OpenGL/Vulkan translation backend (auto-selected from PE imports unless manually overridden)")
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
        .help("Select the Vulkan-on-Metal ICD driver (used by DXVK, vkd3d-proton, and Vulkan backends; none for 1-hop DXMT)")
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
        .help("Overlay Apple's native Metal Performance HUD (FPS, frame time, GPU memory) on the game window")
    }

    private var benchmarkSection: some View {
        GroupBox("Performance & Telemetry") {
            if let bench = game.latestBenchmark {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 130, maximum: 200), alignment: .leading)],
                    alignment: .leading,
                    spacing: 16
                ) {
                    metricItem(label: "Verdict", value: bench.status?.rawValue ?? "untested")
                    metricItem(label: "Run Duration", value: bench.coldLaunchMs.map { "\($0) ms" } ?? "—")
                    if let fps = bench.steadyStateFps {
                        metricItem(label: "Steady FPS", value: String(format: "%.1f FPS", fps))
                    }
                    metricItem(
                        label: "Peak Unified RAM",
                        value: bench.peakRssMb.map { String(format: "%.1f MB", $0) } ?? "—"
                    )
                    metricItem(
                        label: "Zero-Orphan Reap",
                        value: bench.cleanShutdownVerified.map { $0 ? "Passed" : "Failed" } ?? "—"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            } else {
                Text("No run recorded yet. Launch the game to capture unified-memory and process reaper telemetry.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
        }
    }

    private var technicalDetailsSection: some View {
        DisclosureGroup("Technical Telemetry & Launch Environment", isExpanded: $showEnvPreview) {
            VStack(alignment: .leading, spacing: 14) {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow {
                        Text("Executable Path:")
                            .foregroundStyle(.secondary)
                        Text(game.executablePath)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(game.executablePath)
                    }
                    GridRow {
                        Text("PE Architecture:")
                            .foregroundStyle(.secondary)
                        Text("\(game.peMetadata.machine.rawValue) (64-bit: \(game.peMetadata.is64Bit ? "true" : "false")) · Ladder Rung \(game.ladderRung)")
                            .font(.caption.monospaced())
                    }
                    GridRow {
                        Text("Subsystem & Alignment:")
                            .foregroundStyle(.secondary)
                        Text("\(game.peMetadata.subsystem.rawValue) · \(game.peMetadata.sectionAlignmentBytes) bytes")
                            .font(.caption.monospaced())
                    }
                    GridRow {
                        Text("Imported Graphics APIs:")
                            .foregroundStyle(.secondary)
                        Text(game.peMetadata.importedGraphicsApis.map(\.rawValue).joined(separator: ", "))
                            .font(.caption.monospaced())
                    }
                    GridRow {
                        Text("Detected Runtime Tags:")
                            .foregroundStyle(.secondary)
                        Text(game.peMetadata.detectedRuntimeTags.map(\.rawValue).joined(separator: ", "))
                            .font(.caption.monospaced())
                    }
                }

                if game.peMetadata.detectedRuntimeTags.contains(.steamstubDrm) {
                    Text("Executable contains a Valve .bind section (exits 53 without active Steam). Install 'steam_client' in Bottle Settings to launch via Steam.")
                        .font(.caption.monospaced())
                        .foregroundStyle(.orange)
                }

                if let plan = store.synthesizePreviewPlan(for: game) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !plan.arguments.isEmpty {
                            Text("ARGS=\(plan.arguments.joined(separator: " "))")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        ForEach(plan.environment.keys.sorted(), id: \.self) { key in
                            Text("\(key)=\(plan.environment[key] ?? "")")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                } else {
                    Text("Assigned Engine or Bottle unavailable.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    private func metricItem(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospaced())
        }
    }
}
