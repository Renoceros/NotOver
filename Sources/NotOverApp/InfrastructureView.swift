import SwiftUI
import NotOverModels

/// Technical management tab for APFS bottles, HiDPI presets, and FOSS Engine Bundles.
struct InfrastructureView: View {
    @Bindable var store: AppStore
    @State private var selectedBottleForSettings: BottleConfig?
    @State private var selectedBottleForInstaller: BottleConfig?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                bottlesSection
                Divider()
                EngineCatalogContent(store: store)
            }
            .padding(24)
            .frame(maxWidth: 1020, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $selectedBottleForSettings) { bottle in
            BottleSettingsSheet(store: store, bottle: bottle)
        }
        .sheet(item: $selectedBottleForInstaller) { bottle in
            RunInstallerSheet(store: store, preselectedBottleId: bottle.bottleId)
        }
    }

    private var bottlesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("APFS Bottles (\(store.bottles.count))")
                        .font(.title3.bold())
                    Text("Isolated Wine prefixes cloned with APFS copy-on-write, display scaling, and cached runtime verbs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Purge Global ShaderVault") {
                    store.purgeShaderVault()
                }
                .controlSize(.small)
                .help("Delete cached Metal, DXMT, DXVK, and KosmicKrisp shaders across all bottles")
            }

            if store.bottles.isEmpty {
                GroupBox {
                    Text("No APFS bottles provisioned yet. Add a game or run an installer from the Games tab.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(store.bottles) { bottle in
                        bottleRowCard(bottle)
                    }
                }
            }
        }
    }

    private func bottleRowCard(_ bottle: BottleConfig) -> some View {
        let linkedGames = store.games.filter { $0.bottleId == bottle.bottleId }
        let anyRunning = linkedGames.contains { store.runningGameIds.contains($0.gameId) }
        let isStopping = store.stoppingBottleIds.contains(bottle.bottleId)
        let isRetinaHiDPI = bottle.displayConfig.retinaMode && bottle.displayConfig.dpi >= 144

        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(bottle.displayName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(bottle.displayName)

                    Text(
                        bottle.displayConfig.retinaMode
                            ? "Retina · \(bottle.displayConfig.dpi) DPI"
                            : "Standard · \(bottle.displayConfig.dpi) DPI"
                    )
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(
                        (isRetinaHiDPI ? Color.accentColor : Color.secondary).opacity(0.14),
                        in: Capsule()
                    )
                    .foregroundStyle(isRetinaHiDPI ? Color.accentColor : Color.secondary)
                    .fixedSize()
                }

                Text("\(bottle.engineId) · \(bottle.windowsVersion.rawValue.uppercased()) · \(bottle.syncPrimitive.rawValue) · ShaderVault \(bottle.shaderVaultEnabled ? "ON" : "OFF")")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if !bottle.installedVerbs.isEmpty {
                    Text("Verbs: \(bottle.installedVerbs.joined(separator: ", "))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button {
                    store.forceStopBottleProcesses(bottleId: bottle.bottleId)
                } label: {
                    if isStopping {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Shutting down...")
                        }
                    } else {
                        Text("Force Kill")
                    }
                }
                .controlSize(.small)
                .disabled(store.isBusy || isStopping)
                .help("Terminate any running or hung Wine processes in this bottle")

                Button("Run Installer...") {
                    selectedBottleForInstaller = bottle
                }
                .controlSize(.small)
                .disabled(store.isBusy || anyRunning || isStopping)
                .help("Run a patch, mod, or setup executable inside this bottle")

                Button("Configure...") {
                    selectedBottleForSettings = bottle
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(anyRunning || isStopping)
                .help("Configure Retina DPI, Windows version, sync mode, engine bundle, and verbs for this bottle")
            }
            .fixedSize()
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
        )
    }
}
