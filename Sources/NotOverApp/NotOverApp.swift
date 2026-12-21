import AppKit
import SwiftUI
import NotOverModels

@main
struct NotOverApplication: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup("NotOver — Zero-VM FOSS Game Orchestrator") {
            RootWorkspaceView(store: store)
                .frame(minWidth: 980, minHeight: 640)
                .task {
                    if let logoURL = Bundle.main.url(forResource: "NotOverLogo", withExtension: "png"),
                       let img = NSImage(contentsOf: logoURL) {
                        NSApplication.shared.applicationIconImage = img
                    }
                    await store.reloadAll()
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Refresh Catalog & Engines") {
                    Task { await store.reloadAll() }
                }
                .keyboardShortcut("r", modifiers: [.command])
            }
        }
    }
}

struct RootWorkspaceView: View {
    @Bindable var store: AppStore
    @State private var showAddLocalSheet = false
    @State private var showRunInstallerSheet = false
    @State private var showSteamDepotSheet = false
    @State private var showEngineCatalogSheet = false

    var body: some View {
        NavigationSplitView {
            SidebarLibraryView(
                store: store,
                onAddLocal: { showAddLocalSheet = true },
                onAddSteamDepot: { showSteamDepotSheet = true }
            )
            .navigationSplitViewColumnWidth(min: 250, ideal: 280, max: 340)
        } detail: {
            VStack(spacing: 0) {
                StatusBannerStrip(store: store)

                if let game = store.selectedGame {
                    GameInspectorView(store: store, game: game)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyLibraryStateView(
                        hasEngine: !store.engines.isEmpty,
                        onAddLocal: { showAddLocalSheet = true },
                        onRunInstaller: { showRunInstallerSheet = true },
                        onInstallPicoPark: {
                            store.installSteamWindowsDepot(
                                appId: 239030,
                                title: "Papers, Please",
                                ladderRung: 1
                            )
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                Divider()
                LiveConsoleDrawer(store: store)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showAddLocalSheet = true
                } label: {
                    Label("Add Windows .exe", systemImage: "plus.app")
                }
                .help("Select a local Windows .exe, inspect its PE headers, and create an isolated APFS bottle")

                Button {
                    showRunInstallerSheet = true
                } label: {
                    Label("Run Installer", systemImage: "doc.badge.gearshape")
                }
                .help("Run a Windows game installer (.exe or .msi) in an isolated bottle and then select the installed game executable")

                Button {
                    showSteamDepotSheet = true
                } label: {
                    Label("Install Steam Depot", systemImage: "arrow.down.circle")
                }
                .help("Download a Windows Steam game depot directly via DepotDownloader QR login without touching macOS Steam")

                Button {
                    showEngineCatalogSheet = true
                } label: {
                    Label("Engines", systemImage: "shippingbox")
                }
                .help("Manage installed FOSS Engine Bundles, fetch checksummed engine catalogs, or register NotOver in Steam Play")

                Button {
                    store.isConsoleExpanded.toggle()
                } label: {
                    Label("Console", systemImage: "terminal")
                }
                .help("Show or hide the live Wine runtime log and Steam QR console drawer")

                Button {
                    Task { await store.reloadAll() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Reload game profiles, APFS bottles, and FOSS Engine Bundles from disk (Cmd+R)")
            }
        }
        .sheet(isPresented: $showAddLocalSheet) {
            AddLocalExecutableSheet(store: store)
        }
        .sheet(isPresented: $showRunInstallerSheet) {
            RunInstallerSheet(store: store)
        }
        .sheet(isPresented: $showSteamDepotSheet) {
            InstallSteamDepotSheet(store: store)
        }
        .sheet(isPresented: $showEngineCatalogSheet) {
            EngineCatalogView(store: store)
        }
    }
}

struct SidebarLibraryView: View {
    @Bindable var store: AppStore
    let onAddLocal: () -> Void
    let onAddSteamDepot: () -> Void

    var body: some View {
        List(selection: $store.selectedGameId) {
            Section("Windows Games (\(store.games.count))") {
                if store.games.isEmpty {
                    Text("No games added yet")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(store.games) { game in
                        HStack(spacing: 8) {
                            GameIconView(game: game, size: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(game.title)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("[R\(game.ladderRung)]")
                                        .font(.caption2.monospaced().bold())
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                }
                                Text("\(game.peMetadata.machine.rawValue) · \(game.graphicsRoute.backend.rawValue)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }

                            Spacer(minLength: 4)

                            if store.runningGameIds.contains(game.gameId) {
                                Text("ACTIVE")
                                    .font(.caption2.monospaced().bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.2), in: Capsule())
                                    .foregroundStyle(.green)
                                    .fixedSize()
                            }
                        }
                        .tag(game.gameId)
                    }
                }
            }

            Section("FOSS Engines (\(store.engines.count))") {
                if store.engines.isEmpty {
                    Text("No Engine Bundles found")
                        .foregroundStyle(.orange)
                        .font(.caption)
                } else {
                    ForEach(store.engines) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.manifest.engineId)
                                .font(.caption.monospaced().bold())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("Wine \(item.manifest.components.wine.version) · \(item.manifest.translationProfile.rawValue)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }

            Section("APFS Bottles (\(store.bottles.count))") {
                ForEach(store.bottles) { bottle in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bottle.displayName)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(bottle.windowsVersion.rawValue) · \(bottle.syncPrimitive.rawValue) · Vault: \(bottle.shaderVaultEnabled ? "ON" : "OFF")")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct StatusBannerStrip: View {
    let store: AppStore

    var body: some View {
        if let error = store.errorMessage {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(error)
                    .font(.caption.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Dismiss") {
                    store.errorMessage = nil
                }
                .buttonStyle(.plain)
                .font(.caption)
                .fixedSize()
                .help("Dismiss this error banner")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.red.opacity(0.12))
        } else if let status = store.statusMessage {
            HStack {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(.secondary)
                Text(status)
                    .font(.caption.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04))
        }
    }
}

struct EmptyLibraryStateView: View {
    let hasEngine: Bool
    let onAddLocal: () -> Void
    let onRunInstaller: () -> Void
    let onInstallPicoPark: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let logoURL = Bundle.main.url(forResource: "NotOverLogo", withExtension: "png"),
               let nsImg = NSImage(contentsOf: logoURL) {
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            } else {
                Image(systemName: "cpu")
                    .font(.system(size: 42))
                    .foregroundStyle(.secondary)
            }

            Text("NotOver Zero-VM Orchestrator")
                .font(.title2.bold())

            Text("Run unmodified Windows games in a single native macOS arm64 process via open-source translation layers (Wine + FEX-darwin + DXMT + KosmicKrisp).")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 520)

            if !hasEngine {
                Text("[NOTICE] Assemble or install an open-source Engine Bundle in ~/Library/Application Support/NotOver/Engines/ first.")
                    .font(.caption.monospaced())
                    .foregroundStyle(.orange)
            }

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button("Add Local Windows .exe") {
                        onAddLocal()
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Browse for an existing Windows .exe on your Mac and provision an isolated bottle")

                    Button("Run Installer (.exe / .msi)") {
                        onRunInstaller()
                    }
                    .buttonStyle(.bordered)
                    .help("Run a Windows setup .exe or .msi in an isolated bottle, then pick the installed game executable")
                }

                Button("Fetch Rung 1 MMMVP: Papers, Please (Steam QR)") {
                    onInstallPicoPark()
                }
                .buttonStyle(.bordered)
                .help("Download the Windows Steam depot of Papers, Please (AppID 239030) using a Steam Mobile App QR scan")
            }
        }
        .padding(32)
    }
}
