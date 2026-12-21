import SwiftUI
import NotOverModels

struct GameInspectorView: View {
    @Bindable var store: AppStore
    let game: GameProfile
    @State private var showEnvPreview = false
    @State private var showBottleSettings = false

    private var isRunning: Bool {
        store.runningGameIds.contains(game.gameId)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                Divider()
                graphicsRoutingSection
                peTelemetrySection
                benchmarkSection
                environmentPreviewSection
            }
            .padding(24)
        }
        .sheet(isPresented: $showBottleSettings) {
            BottleSettingsSheet(store: store, game: game)
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 16) {
            GameIconView(game: game, size: 54)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("[RUNG \(game.ladderRung)]")
                        .font(.caption.monospaced().bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        .fixedSize()

                    Text(game.title)
                        .font(.title.bold())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(game.title)
                }

                Text(game.executablePath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(game.executablePath)

                if let sample = store.liveTelemetry[game.gameId] {
                    Text(
                        String(
                            format: "[LIVE] PID %d · Footprint %.1f MB (Peak %.1f MB) · Elapsed %.0fs",
                            sample.pid,
                            sample.physicalFootprintMb,
                            sample.peakPhysicalFootprintMb,
                            sample.elapsedSeconds
                        )
                    )
                    .font(.caption.monospaced())
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                if isRunning {
                    Button(role: .destructive) {
                        store.stopGame(game)
                    } label: {
                        Label("Stop & Reap", systemImage: "stop.fill")
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .help("Terminate the game process group and cleanly shut down wineserver with zero orphan processes")
                } else {
                    Button {
                        store.launchGame(game)
                    } label: {
                        Label("Launch", systemImage: "play.fill")
                            .padding(.horizontal, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.engines.isEmpty)
                    .help("Launch this Windows game in its isolated APFS bottle using the configured graphics backend")
                }

                Button {
                    showBottleSettings = true
                } label: {
                    Label("Bottle", systemImage: "slider.horizontal.3")
                }
                .disabled(isRunning)
                .help("Configure this game's APFS bottle: Engine Bundle, Windows version, sync mode, Retina DPI, virtual desktop, and dependency verbs")

                Button {
                    store.exportAppShortcut(for: game)
                } label: {
                    Label("Export .app", systemImage: "arrow.up.forward.app")
                }
                .help("Create a lightweight ~8 KB Spotlight/Dock launcher shortcut in ~/Applications/NotOver Games/ (does not copy game files)")

                Button(role: .destructive) {
                    Task { await store.deleteGame(game, alsoDeleteBottle: true) }
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete Game Profile and Bottle")
                .help("Delete this game profile and its isolated APFS bottle (original game files on disk are kept)")
                .disabled(isRunning)
            }
            .fixedSize()
        }
    }

    private var graphicsRoutingSection: some View {
        GroupBox("Graphics Translation & Metal 4 Routing") {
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

                Text("Selection Mode: \(game.graphicsRoute.selectionMode.rawValue)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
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

    private var peTelemetrySection: some View {
        GroupBox("Static PE Binary Telemetry (NotOverPE)") {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    Text("PE Architecture:")
                        .foregroundStyle(.secondary)
                    Text("\(game.peMetadata.machine.rawValue) (64-bit: \(game.peMetadata.is64Bit ? "true" : "false"))")
                        .font(.body.monospaced())
                }
                GridRow {
                    Text("Subsystem & Alignment:")
                        .foregroundStyle(.secondary)
                    Text("\(game.peMetadata.subsystem.rawValue) · \(game.peMetadata.sectionAlignmentBytes) bytes")
                        .font(.body.monospaced())
                }
                GridRow {
                    Text("Imported Graphics APIs:")
                        .foregroundStyle(.secondary)
                    Text(game.peMetadata.importedGraphicsApis.map(\.rawValue).joined(separator: ", "))
                        .font(.body.monospaced())
                }
                GridRow {
                    Text("Detected Runtime Tags:")
                        .foregroundStyle(.secondary)
                    Text(game.peMetadata.detectedRuntimeTags.map(\.rawValue).joined(separator: ", "))
                        .font(.body.monospaced())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)

            if game.peMetadata.detectedRuntimeTags.contains(.steamstubDrm) {
                Text("[STEAMSTUB DRM] Executable contains a Valve .bind section (exits 53 without active Steam). Install 'steam_client' in Bottle Settings to launch via Steam.")
                    .font(.caption.monospaced())
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            }
        }
    }

    private var benchmarkSection: some View {
        GroupBox("Latest Hardware Telemetry Benchmark") {
            if let bench = game.latestBenchmark {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 120, maximum: 180), alignment: .leading)],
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
                        value: bench.cleanShutdownVerified.map { $0 ? "[PASS]" : "[FAIL]" } ?? "—"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            } else {
                Text("No run recorded yet. Launch the executable to capture Mach unified-memory and reaper metrics.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
        }
    }

    private var environmentPreviewSection: some View {
        DisclosureGroup("Deterministic Launch Environment Contract", isExpanded: $showEnvPreview) {
            if let plan = store.synthesizePreviewPlan(for: game) {
                VStack(alignment: .leading, spacing: 4) {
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
