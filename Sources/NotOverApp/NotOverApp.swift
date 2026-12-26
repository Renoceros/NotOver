import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverModels

@main
struct NotOverApplication: App {
    @State private var store = AppStore()
    @State private var updater = UpdateController()

    var body: some Scene {
        WindowGroup("NotOver") {
            RootWorkspaceView(store: store)
                .frame(minWidth: 980, minHeight: 660)
                .task {
                    // Only inject a fallback Dock icon when run outside a packaged .app bundle
                    // (e.g. `swift run`), so packaged builds preserve Assets.car dynamic themes.
                    if Bundle.main.bundleURL.pathExtension != "app",
                       let logoURL = Bundle.main.url(forResource: "NotOverLogo", withExtension: "png"),
                       let img = NSImage(contentsOf: logoURL) {
                        NSApplication.shared.applicationIconImage = img
                    }
                    await store.reloadAll()
                }
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("Refresh Catalog & Engines") {
                    Task { await store.reloadAll() }
                }
                .keyboardShortcut("r", modifiers: [.command])
            }
        }

        Settings {
            NotOverSettingsView(updater: updater)
        }
    }
}

struct NotOverSettingsView: View {
    @AppStorage("notover.advancedMode") private var advancedMode = false
    @Bindable var updater: UpdateController

    var body: some View {
        Form {
            Section("Interface") {
                Toggle("Advanced Mode", isOn: $advancedMode)
                Text("Show Bottles & Engines, Console & Tools, PE inspection, ShaderVault, DXMT/ICD/MetalFX controls, and live runtime telemetry.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Software Updates") {
                Toggle("Automatically check for updates", isOn: $updater.automaticallyChecksForUpdates)
                    .disabled(!updater.isConfigured)

                HStack {
                    Button("Check for Updates Now") {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates)

                    Spacer()

                    if !updater.isConfigured {
                        Text("Requires packaged NotOver.app")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let checkedAt = updater.lastUpdateCheckDate {
                        Text("Checked \(checkedAt, style: .relative) ago")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .navigationTitle("Settings")
    }
}

enum AppTab: Hashable {
    case library
    case infrastructure
    case diagnostics
}

struct RootWorkspaceView: View {
    @AppStorage("notover.advancedMode") private var advancedMode = false
    @Bindable var store: AppStore
    @State private var selectedTab: AppTab = .library
    @State private var showAddLocalSheet = false
    @State private var showRunInstallerSheet = false
    @State private var showSteamDepotSheet = false
    @State private var showImportRecipeSheet = false

    var body: some View {
        VStack(spacing: 0) {
            StatusBannerStrip(
                store: store,
                advancedMode: advancedMode,
                onOpenConsole: {
                    if advancedMode {
                        selectedTab = .diagnostics
                    }
                }
            )

            if advancedMode {
                TabView(selection: $selectedTab) {
                    Tab("Games", systemImage: "square.grid.2x2.fill", value: AppTab.library) {
                        GamesLibraryView(
                            store: store,
                            onAddLocal: { showAddLocalSheet = true },
                            onRunInstaller: { showRunInstallerSheet = true },
                            onAddSteamDepot: { showSteamDepotSheet = true }
                        )
                    }

                    Tab("Bottles & Engines", systemImage: "shippingbox.fill", value: AppTab.infrastructure) {
                        InfrastructureView(store: store)
                    }

                    Tab("Console & Tools", systemImage: "terminal.fill", value: AppTab.diagnostics) {
                        DiagnosticsView(store: store)
                    }
                }
            } else {
                GamesLibraryView(
                    store: store,
                    onAddLocal: { showAddLocalSheet = true },
                    onRunInstaller: { showRunInstallerSheet = true },
                    onAddSteamDepot: { showSteamDepotSheet = true }
                )
            }
        }
        .onChange(of: advancedMode) { _, enabled in
            if !enabled {
                selectedTab = .library
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showAddLocalSheet = true
                } label: {
                    Label("Add Game", systemImage: "plus")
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
                    Label("Steam Depot", systemImage: "arrow.down.circle")
                }
                .help("Download a Windows Steam game depot directly via DepotDownloader QR login without touching macOS Steam")

                Button {
                    showImportRecipeSheet = true
                } label: {
                    Label("Import .notover", systemImage: "square.and.arrow.down")
                }
                .help("Import a shared .notover bundle or .notover.json recipe and provision a bottle automatically")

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
        .sheet(isPresented: $showImportRecipeSheet, onDismiss: {
            store.pendingImportURL = nil
        }) {
            ImportRecipeSheet(store: store, initialFileURL: store.pendingImportURL)
        }
        .onOpenURL { url in
            let ext = url.pathExtension.lowercased()
            if ext == "notover" || ext == "json" {
                store.pendingImportURL = url
                showImportRecipeSheet = true
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                let ext = url.pathExtension.lowercased()
                guard ext == "notover" || ext == "json" else { return }
                Task { @MainActor in
                    store.pendingImportURL = url
                    showImportRecipeSheet = true
                }
            }
            return true
        }
    }
}

struct StatusBannerStrip: View {
    let store: AppStore
    let advancedMode: Bool
    let onOpenConsole: () -> Void

    var body: some View {
        if let error = store.errorMessage {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(error)
                    .font(.caption)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if advancedMode {
                    Button("Open Console") {
                        onOpenConsole()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help("Switch to the Console & Tools tab to view full runtime logs")
                }
                Button("Dismiss") {
                    store.errorMessage = nil
                }
                .buttonStyle(.plain)
                .font(.caption)
                .fixedSize()
                .help("Dismiss this error banner")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.red.opacity(0.12))
        } else if let exportedURL = store.lastExportedAppURL {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Exported \(exportedURL.lastPathComponent) to \(exportedURL.deletingLastPathComponent().path)")
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                Button("Dismiss") {
                    store.lastExportedAppURL = nil
                }
                .buttonStyle(.plain)
                .font(.caption)
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.green.opacity(0.10))
        } else if advancedMode, let status = store.statusMessage, store.isBusy || !store.runningGameIds.isEmpty {
            HStack(spacing: 10) {
                if store.isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                Text(status)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Console") {
                    onOpenConsole()
                }
                .controlSize(.small)
                .fixedSize()
                .help("View live Wine output and QR codes in the Console & Tools tab")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04))
        }
    }
}

struct EmptyLibraryStateView: View {
    @Environment(\.colorScheme) private var colorScheme
    let hasEngine: Bool
    let onAddLocal: () -> Void
    let onRunInstaller: () -> Void
    let onInstallPicoPark: () -> Void

    var body: some View {
        let logoName = (colorScheme == .dark && Bundle.main.url(forResource: "NotOverLogoDark", withExtension: "png") != nil)
            ? "NotOverLogoDark"
            : "NotOverLogo"
        VStack(spacing: 16) {
            if let logoURL = Bundle.main.url(forResource: logoName, withExtension: "png"),
               let nsImg = NSImage(contentsOf: logoURL) {
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            } else {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(.secondary)
            }

            Text("Welcome to NotOver")
                .font(.title.bold())

            Text("Play unmodified Windows games natively on Apple Silicon via open-source Wine, FEX, DXMT, and KosmicKrisp.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 480)

            if !hasEngine {
                Text("No Engine Bundle installed yet. Switch to Bottles & Engines to fetch or register an engine.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button("Add Windows .exe") {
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

                Button("Install Sample: Papers, Please (Steam QR)") {
                    onInstallPicoPark()
                }
                .buttonStyle(.bordered)
                .help("Download the Windows Steam depot of Papers, Please (AppID 239030) using a Steam Mobile App QR scan")
            }
        }
        .padding(32)
    }
}
