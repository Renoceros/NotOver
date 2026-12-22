import AppKit
import SwiftUI
import NotOverCore
import NotOverModels

struct BottleSettingsSheet: View {
    @AppStorage("notover.advancedMode") private var advancedMode = false
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore
    let bottleId: UUID
    let contextTitle: String

    init(store: AppStore, game: GameProfile) {
        self.store = store
        self.bottleId = game.bottleId
        self.contextTitle = game.title
    }

    init(store: AppStore, bottle: BottleConfig) {
        self.store = store
        self.bottleId = bottle.bottleId
        self.contextTitle = bottle.displayName
    }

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
    @State private var driveMappings: [String: String] = [:]
    @State private var selectedNewDriveLetter: String = "e:"
    @State private var showRunInstallerSheet: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Bottle & Display Settings — \(contextTitle)")
                .font(.title3.bold())
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(contextTitle)

            if let currentBottle = bottle {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        GroupBox("External Storage / SSD Drives (Scoped Mounts)") {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Wine's host Z:\\ stays quarantined. Mount a portable SSD or games folder to a Windows drive letter (e.g. E:\\) so launchers like HoYoPlay can locate and update existing installs.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)

                                ForEach(driveMappings.keys.sorted(), id: \.self) { drive in
                                    HStack(spacing: 8) {
                                        Text(drive.uppercased())
                                            .font(.caption.monospaced().bold())
                                            .foregroundStyle(.green)
                                            .frame(width: 28, alignment: .leading)
                                        Text(driveMappings[drive] ?? "")
                                            .font(.caption.monospaced())
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .help(driveMappings[drive] ?? "")
                                        Spacer()
                                        Button("Remove", role: .destructive) {
                                            driveMappings.removeValue(forKey: drive)
                                            store.updateBottleDriveMappings(bottleId: bottleId, driveMappings: driveMappings)
                                        }
                                        .controlSize(.small)
                                        .help("Unmount the \(drive.uppercased()) folder mapping immediately")
                                    }
                                }

                                HStack(spacing: 8) {
                                    Picker("Drive Letter", selection: $selectedNewDriveLetter) {
                                        ForEach(["e:", "f:", "g:", "h:", "m:", "s:"], id: \.self) { letter in
                                            Text(letter.uppercased()).tag(letter)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 68)
                                    .help("Choose a Windows drive letter for the mounted SSD or external folder")

                                    Button("Mount SSD / Folder...") {
                                        chooseDriveFolder()
                                    }
                                    .controlSize(.small)
                                    .buttonStyle(.borderedProminent)
                                    .help("Pick a macOS folder or /Volumes/<SSD> drive and immediately expose it inside this bottle as \(selectedNewDriveLetter.uppercased())\\")
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        }

                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                            if advancedMode && !store.engines.isEmpty {
                                GridRow {
                                    Text("Engine Bundle")
                                        .foregroundStyle(.secondary)
                                        .gridColumnAlignment(.trailing)
                                    Picker("", selection: $selectedEngineId) {
                                        ForEach(store.engines) { item in
                                            Text(item.manifest.engineId).tag(item.id)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .help("Select which FOSS Engine Bundle runs this bottle (allows A/B testing or upgrading engines per game)")
                                }
                            }

                            GridRow {
                                Text("Windows Version")
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $windowsVersion) {
                                    ForEach(WindowsVersion.allCases, id: \.self) { ver in
                                        Text(ver.rawValue.uppercased()).tag(ver)
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help("Windows OS version reported by Wine inside this bottle")
                            }

                            if advancedMode {
                                GridRow {
                                    Text("Sync Primitive")
                                        .foregroundStyle(.secondary)
                                    Picker("", selection: $syncPrimitive) {
                                        ForEach(SyncPrimitive.allCases, id: \.self) { sync in
                                            Text(sync.rawValue).tag(sync)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .help("Thread synchronization primitive (msync uses Mach semaphores for lowest overhead on macOS)")
                                }
                            }

                            GridRow {
                                Text("Display & Cache")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 8) {
                                    Toggle("Retina / HiDPI Mode (winemac.drv)", isOn: $retinaMode)
                                        .help("Render at native Apple Retina pixel density instead of scaled 1x resolution")
                                    if advancedMode {
                                        Toggle("Global ShaderVault Cache", isOn: $shaderVaultEnabled)
                                            .help("Persist compiled Metal, DXMT, DXVK, and KosmicKrisp shaders across bottle resets")
                                    }
                                    Toggle("Virtual Desktop", isOn: $virtualDesktopEnabled)
                                        .help("Contain the game inside a fixed-size Wine virtual desktop window")
                                    if virtualDesktopEnabled {
                                        HStack(spacing: 8) {
                                            TextField("", text: $vdWidthText, prompt: Text("Width"))
                                                .textFieldStyle(.roundedBorder)
                                                .frame(width: 90)
                                                .help("Virtual desktop width in pixels")
                                            Text("x")
                                                .foregroundStyle(.secondary)
                                            TextField("", text: $vdHeightText, prompt: Text("Height"))
                                                .textFieldStyle(.roundedBorder)
                                                .frame(width: 90)
                                                .help("Virtual desktop height in pixels")
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            GridRow {
                                Text("LogPixels DPI")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 12) {
                                        Slider(value: $dpi, in: 96...384, step: 24)
                                            .help("Windows UI scaling DPI written to registry LogPixels (96 = 100%, 192 = 200%)")
                                        Text("\(Int(dpi))")
                                            .font(.caption.monospaced())
                                            .frame(width: 36, alignment: .trailing)
                                    }

                                    HStack(spacing: 8) {
                                        Button("1x (96 DPI)") {
                                            dpi = 96
                                        }
                                        .controlSize(.small)
                                        .help("Standard 100% DPI scaling")

                                        Button("1.5x (144 DPI)") {
                                            retinaMode = true
                                            dpi = 144
                                        }
                                        .controlSize(.small)
                                        .help("Enable Retina surface with 150% UI scaling")

                                        Button("2x Mac Retina (192 DPI)") {
                                            retinaMode = true
                                            dpi = 192
                                        }
                                        .controlSize(.small)
                                        .buttonStyle(.borderedProminent)
                                        .help("Recommended for native crisp Mac Retina rendering: enables Retina Mode and 200% Windows DPI")
                                    }

                                    Text(
                                        retinaMode && dpi >= 144
                                            ? "Native Retina HiDPI active: apps render crisp 2x pixels while preserving readable UI scale."
                                            : "Tip: Enable Retina Mode + 192 DPI (2x Mac Retina) for sharp native text and UI in launchers and games."
                                    )
                                    .font(.caption)
                                    .foregroundStyle(retinaMode && dpi >= 144 ? Color.secondary : Color.orange)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        GroupBox("Dependency Verbs (SHA-256 Cached)") {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(DependencyVerbInstaller.builtinCatalog) { spec in
                                    let installed = currentBottle.installedVerbs.contains(spec.id)
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(spec.id)
                                                .font(.caption.monospaced().bold())
                                            Text(spec.displayName)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(maxHeight: 430)

                HStack(spacing: 10) {
                    Button("Purge ShaderVault") {
                        store.purgeShaderVault()
                    }
                    .help("Delete all cached Metal, DXMT, DXVK, and KosmicKrisp shaders to reclaim disk space or fix shader corruption")

                    Button("Run Installer...") {
                        showRunInstallerSheet = true
                    }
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
                        updated.driveMappings = driveMappings.isEmpty ? nil : driveMappings
                        store.saveAndApplyBottleConfig(updated)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Save bottle settings and apply Retina, DPI, and virtual desktop keys to the Wine registry")
                }
            } else {
                Text("Bottle configuration not found for ID \(bottleId.uuidString).")
                    .foregroundStyle(.red)
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                        .help("Close this settings sheet")
                }
            }
        }
        .padding(24)
        .frame(width: 620)
        .sheet(isPresented: $showRunInstallerSheet) {
            RunInstallerSheet(store: store, preselectedBottleId: bottleId)
        }
        .onAppear {
            if let loaded = store.bottles.first(where: { $0.bottleId == bottleId }) {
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
                driveMappings = loaded.driveMappings ?? [:]
            }
        }
    }

    private func chooseDriveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Mount as \(selectedNewDriveLetter.uppercased())\\"
        if panel.runModal() == .OK, let url = panel.url {
            driveMappings[selectedNewDriveLetter.lowercased()] = url.standardizedFileURL.path
            store.updateBottleDriveMappings(bottleId: bottleId, driveMappings: driveMappings)
        }
    }
}
