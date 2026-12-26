import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverModels

@main
struct NotOverApplication: App {
    @Environment(\.openWindow) private var openWindow
    @State private var store = AppStore()
    @State private var updater = UpdateController()
    @State private var selectedHelpTopic: HelpTopic = .gettingStarted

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
            CommandGroup(replacing: .help) {
                Button("NotOver Help & Wiki") {
                    selectedHelpTopic = .gettingStarted
                    openWindow(id: "help-wiki")
                }
                .keyboardShortcut("?", modifiers: [.command])

                Button("CLI Command Reference") {
                    selectedHelpTopic = .cliReference
                    openWindow(id: "help-wiki")
                }
            }
        }

        Window("NotOver Help & Wiki", id: "help-wiki") {
            HelpWikiView(selectedTopic: $selectedHelpTopic)
        }
        .defaultSize(width: 840, height: 600)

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
        ZStack {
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
        .overlay(alignment: .bottom) {
            StatusBannerStrip(
                store: store,
                advancedMode: advancedMode,
                onOpenConsole: {
                    if advancedMode {
                        selectedTab = .diagnostics
                    }
                }
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .animation(.spring(duration: 0.28, bounce: 0.15), value: store.errorMessage != nil)
        .animation(.spring(duration: 0.28, bounce: 0.15), value: store.lastExportedAppURL != nil)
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
        Group {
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
                    Button {
                        store.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Dismiss this error banner")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.red.opacity(0.38), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                .frame(maxWidth: 720)
                .transition(.move(edge: .bottom).combined(with: .opacity))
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
                    Button {
                        store.lastExportedAppURL = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.green.opacity(0.38), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                .frame(maxWidth: 720)
                .transition(.move(edge: .bottom).combined(with: .opacity))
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
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help("View live Wine output and QR codes in the Console & Tools tab")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                .frame(maxWidth: 720)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

struct EmptyLibraryStateView: View {
    @AppStorage("notover.advancedMode") private var advancedMode = false
    @Environment(\.colorScheme) private var colorScheme
    let hasEngine: Bool
    let onAddLocal: () -> Void
    let onRunInstaller: () -> Void
    let onInstallPicoPark: () -> Void

    var body: some View {
        let logoName = (colorScheme == .dark && Bundle.main.url(forResource: "NotOverLogoDark", withExtension: "png") != nil)
            ? "NotOverLogoDark"
            : "NotOverLogo"

        VStack(spacing: 22) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.accentColor.opacity(0.24), .clear],
                            center: .center,
                            startRadius: 12,
                            endRadius: 92
                        )
                    )
                    .frame(width: 184, height: 184)

                if let logoURL = Bundle.main.url(forResource: logoName, withExtension: "png"),
                   let nsImg = NSImage(contentsOf: logoURL) {
                    Image(nsImage: nsImg)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 88, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.36), radius: 12, y: 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(Color.white.opacity(0.22), lineWidth: 1)
                        )
                } else {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 8) {
                Text("Welcome to NotOver")
                    .font(.title.bold())

                Text("Play unmodified Windows games natively on Apple Silicon via open-source Wine, FEX, DXMT, and KosmicKrisp.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 480)
            }

            if !hasEngine {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                    Text(
                        advancedMode
                            ? "No Engine Bundle installed yet. Switch to Bottles & Engines to fetch or register an engine."
                            : "Engine setup required — open Settings or click Reload in the toolbar to finish setup."
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 14) {
                WelcomeActionTile(
                    title: "Add Windows Game",
                    subtitle: "Select an existing .exe on your Mac",
                    systemImage: "plus.app.fill",
                    accented: true,
                    action: onAddLocal
                )

                WelcomeActionTile(
                    title: "Run an Installer",
                    subtitle: "Install from a setup .exe or .msi",
                    systemImage: "shippingbox.and.arrow.backward.fill",
                    accented: false,
                    action: onRunInstaller
                )

                WelcomeActionTile(
                    title: "Sample: Papers, Please",
                    subtitle: "Download via Steam Mobile QR",
                    systemImage: "qrcode.viewfinder",
                    accented: false,
                    action: onInstallPicoPark
                )
            }
        }
        .padding(32)
    }
}

private struct WelcomeActionTile: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let accented: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: systemImage)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(accented ? Color.accentColor : Color.primary.opacity(0.85))
                    .frame(width: 36, height: 36)
                    .background(
                        (accented ? Color.accentColor : Color.primary).opacity(accented ? 0.16 : 0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: 168, alignment: .leading)
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        isHovered
                            ? (accented ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.24))
                            : Color.primary.opacity(0.1),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(isHovered ? 0.14 : 0.05), radius: isHovered ? 10 : 4, y: isHovered ? 4 : 2)
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}
