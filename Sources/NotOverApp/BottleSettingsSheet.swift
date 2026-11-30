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
                            }

                            Picker("Windows Version", selection: $windowsVersion) {
                                ForEach(WindowsVersion.allCases, id: \.self) { ver in
                                    Text(ver.rawValue.uppercased()).tag(ver)
                                }
                            }

                            Picker("Sync Primitive", selection: $syncPrimitive) {
                                ForEach(SyncPrimitive.allCases, id: \.self) { sync in
                                    Text(sync.rawValue).tag(sync)
                                }
                            }

                            Toggle("Retina / HiDPI Mode (winemac.drv)", isOn: $retinaMode)

                            HStack {
                                Text("LogPixels DPI: \(Int(dpi))")
                                    .frame(width: 150, alignment: .leading)
                                Slider(value: $dpi, in: 96...384, step: 24)
                            }

                            Toggle("Global ShaderVault Cache", isOn: $shaderVaultEnabled)

                            Toggle("Virtual Desktop", isOn: $virtualDesktopEnabled)
                            if virtualDesktopEnabled {
                                HStack {
                                    TextField("Width", text: $vdWidthText)
                                    Text("x")
                                    TextField("Height", text: $vdHeightText)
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

                    Spacer()

                    Button("Cancel") { dismiss() }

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
                }
            } else {
                Text("Bottle configuration not found for ID \(game.bottleId.uuidString).")
                    .foregroundStyle(.red)
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                }
            }
        }
        .padding(20)
        .frame(width: 560)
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
