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
                summaryBar
                bottlesSection
                Divider()
                EngineCatalogContent(store: store)
            }
            .padding(24)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .sheet(item: $selectedBottleForSettings) { bottle in
            BottleSettingsSheet(store: store, bottle: bottle)
        }
        .sheet(item: $selectedBottleForInstaller) { bottle in
            RunInstallerSheet(store: store, preselectedBottleId: bottle.bottleId)
        }
    }

    private var summaryBar: some View {
        HStack(spacing: 12) {
            InfraMetricPill(
                icon: "shippingbox.fill",
                label: "APFS Bottles",
                value: "\(store.bottles.count)",
                tint: .accentColor
            )
            InfraMetricPill(
                icon: "cpu.fill",
                label: "Engines",
                value: "\(store.engines.count)",
                tint: .green
            )
            InfraMetricPill(
                icon: "flame.fill",
                label: "Active",
                value: "\(store.runningGameIds.count)",
                tint: store.runningGameIds.isEmpty ? .secondary : .green
            )

            Spacer()

            Button {
                store.purgeShaderVault()
            } label: {
                Label("Purge Global ShaderVault", systemImage: "trash.circle")
            }
            .controlSize(.small)
            .help("Delete cached Metal, DXMT, DXVK, and KosmicKrisp shaders across all bottles")
        }
    }

    private var bottlesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("APFS Bottles")
                    .font(.title3.bold())
                Text("Isolated Wine prefixes cloned with APFS copy-on-write, display scaling, and cached runtime verbs.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if store.bottles.isEmpty {
                Text("No APFS bottles provisioned yet. Add a game or run an installer from the Games tab.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.primary.opacity(0.09), lineWidth: 1)
                    )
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
        let iconTint: Color = anyRunning ? .green : (isRetinaHiDPI ? .accentColor : .secondary)

        return HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(iconTint.opacity(0.14))
                Image(systemName: "shippingbox.fill")
                    .font(.title3)
                    .foregroundStyle(iconTint)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(bottle.displayName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(bottle.displayName)

                    if anyRunning {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(.green)
                                .frame(width: 6, height: 6)
                            Text("Running")
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.15), in: Capsule())
                        .foregroundStyle(.green)
                    }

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

                    Text("\(linkedGames.count) \(linkedGames.count == 1 ? "game" : "games")")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                HStack(spacing: 6) {
                    BottleSpecPill(text: bottle.engineId, highlighted: true)
                    BottleSpecPill(text: bottle.windowsVersion.rawValue.uppercased())
                    BottleSpecPill(text: bottle.syncPrimitive.rawValue)
                    BottleSpecPill(text: bottle.shaderVaultEnabled ? "ShaderVault ON" : "ShaderVault OFF")
                }

                if !bottle.installedVerbs.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(bottle.installedVerbs.prefix(5), id: \.self) { verb in
                            Text(verb)
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.10), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                        if bottle.installedVerbs.count > 5 {
                            Text("+\(bottle.installedVerbs.count - 5) more")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .help(bottle.installedVerbs.joined(separator: ", "))
                        }
                    }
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
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(anyRunning ? Color.green.opacity(0.45) : Color.primary.opacity(0.10), lineWidth: 1)
        )
    }
}

private struct InfraMetricPill: View {
    let icon: String
    let label: String
    let value: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().bold())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
        .overlay(
            Capsule()
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }
}

private struct BottleSpecPill: View {
    let text: String
    var highlighted: Bool = false

    var body: some View {
        Text(text)
            .font(.caption2.monospaced())
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(highlighted ? 0.08 : 0.05), in: Capsule())
            .foregroundStyle(highlighted ? .primary : .secondary)
    }
}
