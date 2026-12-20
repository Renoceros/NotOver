import SwiftUI
import NotOverCore
import NotOverModels

struct BottleSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore
    let game: GameProfile

    @State private var bottle: BottleConfig?
    @State private var selectedEngineId: String = ""
    @State private var retinaMode: Bool = true
    @State private var dpi: Double = 96
    @State private var windowsVersion: WindowsVersion = .win10
    @State private var syncPrimitive: SyncPrimitive = .msync
    @State private var shaderVaultEnabled: Bool = true
    @State private var virtualDesktopEnabled: Bool = false
    @State private var vdWidthText: String = "1280"
    @State private var vdHeightText: String = "720"
    @State private var showRunInstallerSheet: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Bottle & Display Settings — \(game.title)")
                .font(.title3.bold())

            if let currentBottle = bottle {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Form {
                            if !store.engines.isEmpty {
                                Picker("Engine Bundle", selection: $selectedEngineId) {
                                    ForEach(store.engines) { item in
                                        Text(item.manifest.engineId).tag(item.id)
                                    }
                                }
                                .help("Select which FOSS Engine Bundle runs this bottle (allows A/B testing or upgrading engines per game)")
                            }

                            Picker("Windows Version", selection: $windowsVersion) {
                                ForEach(WindowsVersion.allCases, id: \.self) { ver in
                                    Text(ver.rawValue.uppercased()).tag(ver)
                                }
                            }
                            .help("Windows OS version reported by Wine inside this bottle")

                            Picker("Sync Primitive", selection: $syncPrimitive) {
                                ForEach(SyncPrimitive.allCases, id: \.self) { sync in
                                    Text(sync.rawValue).tag(sync)
                                }
                            }
                            .help("Thread synchronization primitive (msync uses Mach semaphores for lowest overhead on macOS)")

                            Toggle("Retina / HiDPI Mode (winemac.drv)", isOn: $retinaMode)
                                .help("Render at native Apple Retina pixel density instead of scaled 1x resolution")

                            HStack {
                                Text("LogPixels DPI: \(Int(dpi))")
                                    .frame(width: 150, alignment: .leading)
                                Slider(value: $dpi, in: 96...384, step: 24)
                                    .help("Windows UI scaling DPI written to registry LogPixels (96 = 100%, 192 = 200%)")
                            }

                            Toggle("Global ShaderVault Cache", isOn: $shaderVaultEnabled)
                                .help("Persist compiled Metal, DXMT, DXVK, and KosmicKrisp shaders across bottle resets")

                            Toggle("Virtual Desktop", isOn: $virtualDesktopEnabled)
                                .help("Contain the game inside a fixed-size Wine virtual desktop window")
                            if virtualDesktopEnabled {
                                HStack {
                                    TextField("Width", text: $vdWidthText)
                                        .help("Virtual desktop width in pixels")
                                    Text("x")
                                    TextField("Height", text: $vdHeightText)
                                        .help("Virtual desktop height in pixels")
                                }
                            }
                        }

                        GroupBox("Dependency Verbs (SHA-256 Cached)") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(DependencyVerbInstaller.builtinCatalog) { spec in
                                    let installed = currentBottle.installedVerbs.contains(spec.id)
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(spec.id)
                                                .font(.caption.monospaced().bold())
                                            Text(spec.displayName)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if installed {
                                            Text("[INSTALLED]")
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.green)
                                        } else {
                                            Button("Install") {
                                                store.installVerb(spec.id, into: currentBottle.bottleId)
                                            }
                                            .controlSize(.small)
                                            .disabled(store.isBusy)
                                            .help("Download (cached locally) and install \(spec.displayName) into this bottle")
                                        }
                                    }
                                }
                            }
                            .padding(6)
                        }
                    }
                }
                .frame(maxHeight: 420)

                HStack {
                    Button("Purge Global ShaderVault") {
                        store.purgeShaderVault()
                    }
                    .controlSize(.small)
                    .help("Delete all cached Metal, DXMT, DXVK, and KosmicKrisp shaders to reclaim disk space or fix shader corruption")

                    Button("Run Installer (.exe / .msi)...") {
                        showRunInstallerSheet = true
                    }
                    .controlSize(.small)
                    .disabled(store.isBusy)
                    .help("Run a custom Windows .exe or .msi installer (patch, DLC, or mod) inside this bottle")

                    Spacer()

                    Button("Cancel") { dismiss() }
                        .help("Close without saving bottle changes")

                    Button("Save & Apply Registry") {
                        var updated = currentBottle
                        if !selectedEngineId.isEmpty {
                            updated.engineId = selectedEngineId
                        }
                        updated.windowsVersion = windowsVersion
                        updated.syncPrimitive = syncPrimitive
                        updated.shaderVaultEnabled = shaderVaultEnabled
                        updated.displayConfig = BottleDisplayConfig(
                            retinaMode: retinaMode,
                            dpi: Int(dpi),
                            virtualDesktop: VirtualDesktopSpec(
                                enabled: virtualDesktopEnabled,
                                width: Int(vdWidthText),
                                height: Int(vdHeightText)
                            )
                        )
                        store.saveAndApplyBottleConfig(updated)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Save bottle settings and apply Retina, DPI, and virtual desktop keys to the Wine registry")
                }
            } else {
                Text("Bottle configuration not found for ID \(game.bottleId.uuidString).")
                    .foregroundStyle(.red)
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                        .help("Close this settings sheet")
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .sheet(isPresented: $showRunInstallerSheet) {
            RunInstallerSheet(store: store, preselectedBottleId: game.bottleId)
        }
        .onAppear {
            if let loaded = store.bottles.first(where: { $0.bottleId == game.bottleId }) {
                bottle = loaded
                selectedEngineId = loaded.engineId
                retinaMode = loaded.displayConfig.retinaMode
                dpi = Double(loaded.displayConfig.dpi)
                windowsVersion = loaded.windowsVersion
                syncPrimitive = loaded.syncPrimitive
                shaderVaultEnabled = loaded.shaderVaultEnabled
                virtualDesktopEnabled = loaded.displayConfig.virtualDesktop.enabled
                if let w = loaded.displayConfig.virtualDesktop.width { vdWidthText = String(w) }
                if let h = loaded.displayConfig.virtualDesktop.height { vdHeightText = String(h) }
            }
        }
    }
}
