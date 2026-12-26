import AppKit
import SwiftUI
import NotOverModels

private enum LibraryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case playing = "Playing"
    case verified = "Verified"

    var id: String { rawValue }
}

/// Primary home library view displaying installed Windows games as a visual card grid.
struct GamesLibraryView: View {
    @AppStorage("notover.advancedMode") private var advancedMode = false
    @Bindable var store: AppStore
    let onAddLocal: () -> Void
    let onRunInstaller: () -> Void
    let onAddSteamDepot: () -> Void

    @State private var searchText: String = ""
    @State private var activeFilter: LibraryFilter = .all
    @FocusState private var isSearchFocused: Bool
    @State private var bottleSettingsGame: GameProfile?
    @State private var editingGame: GameProfile?
    @State private var exportingGame: GameProfile?
    @State private var gamePendingDeletion: GameProfile?
    @State private var selectedDetailGameId: UUID?

    private let columns = [
        GridItem(.adaptive(minimum: 230, maximum: 280), spacing: 20, alignment: .top)
    ]

    private var hasVerifiedGames: Bool {
        store.games.contains { $0.latestBenchmark?.status == .verifiedGold }
    }

    private var availableFilters: [LibraryFilter] {
        var result: [LibraryFilter] = [.all]
        if !store.runningGameIds.isEmpty {
            result.append(.playing)
        }
        if hasVerifiedGames {
            result.append(.verified)
        }
        return result
    }

    private var filteredGames: [GameProfile] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.games.filter { game in
            switch activeFilter {
            case .all:
                break
            case .playing:
                guard store.runningGameIds.contains(game.gameId) else { return false }
            case .verified:
                guard game.latestBenchmark?.status == .verifiedGold else { return false }
            }

            guard !query.isEmpty else { return true }
            if game.title.localizedCaseInsensitiveContains(query) {
                return true
            }
            return advancedMode && game.graphicsRoute.backend.shortDisplayName.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.games.isEmpty {
                    EmptyLibraryStateView(
                        hasEngine: !store.engines.isEmpty,
                        onAddLocal: onAddLocal,
                        onRunInstaller: onRunInstaller,
                        onInstallPicoPark: {
                            store.installSteamWindowsDepot(
                                appId: 239030,
                                title: "Papers, Please",
                                ladderRung: 1
                            )
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if advancedMode && !store.runningGameIds.isEmpty {
                                activeSessionsStrip
                            }

                            if filteredGames.isEmpty {
                                ContentUnavailableView {
                                    Label("No Matching Games", systemImage: "magnifyingglass")
                                } description: {
                                    Text(
                                        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                            ? "No games match the '\(activeFilter.rawValue)' filter."
                                            : "No games match \"\(searchText)\"."
                                    )
                                } actions: {
                                    Button("Clear Filters") {
                                        searchText = ""
                                        activeFilter = .all
                                    }
                                    .controlSize(.small)
                                }
                                .frame(maxWidth: .infinity, minHeight: 280)
                            } else {
                                LazyVGrid(columns: columns, spacing: 20) {
                                    ForEach(filteredGames) { game in
                                        let bottle = store.bottles.first { $0.bottleId == game.bottleId }
                                        let exportedApps = store.exportedAppURLs(for: game)
                                        GameGridCard(
                                            game: game,
                                            bottle: bottle,
                                            advancedMode: advancedMode,
                                            isRunning: store.runningGameIds.contains(game.gameId),
                                            isStopping: store.stoppingGameIds.contains(game.gameId),
                                            canLaunch: !store.engines.isEmpty,
                                            sample: store.liveTelemetry[game.gameId],
                                            exportedAppURLs: exportedApps,
                                            onOpenDetail: {
                                                store.selectedGameId = game.gameId
                                                selectedDetailGameId = game.gameId
                                            },
                                            onToggleRun: {
                                                if store.runningGameIds.contains(game.gameId) {
                                                    store.stopGame(game)
                                                } else {
                                                    store.launchGame(game)
                                                }
                                            },
                                            onOpenBottleSettings: {
                                                bottleSettingsGame = game
                                            },
                                            onEditGame: {
                                                editingGame = game
                                            },
                                            onExportRecipe: {
                                                exportingGame = game
                                            },
                                            onExportApp: {
                                                store.exportAppShortcut(for: game)
                                            },
                                            onRevealApp: {
                                                if !exportedApps.isEmpty {
                                                    NSWorkspace.shared.activateFileViewerSelecting(exportedApps)
                                                }
                                            },
                                            onRemoveApp: {
                                                store.removeAppShortcuts(for: game)
                                            },
                                            onForceKillBottle: {
                                                store.forceStopBottleProcesses(bottleId: game.bottleId)
                                            },
                                            onDelete: {
                                                gamePendingDeletion = game
                                            }
                                        )
                                    }
                                }
                                .animation(.snappy(duration: 0.22), value: filteredGames.map(\.gameId))
                            }
                        }
                        .padding(24)
                    }
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        libraryHeaderBar
                    }
                }
            }
            .onChange(of: store.runningGameIds) { _, running in
                if activeFilter == .playing && running.isEmpty {
                    activeFilter = .all
                }
            }
            .background {
                Button("") {
                    isSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
            }
            .navigationDestination(item: $selectedDetailGameId) { gameId in
                if let current = store.games.first(where: { $0.gameId == gameId }) {
                    GameInspectorView(store: store, game: current)
                } else {
                    ContentUnavailableView("Game Removed", systemImage: "gamecontroller")
                }
            }
        }
        .sheet(item: $bottleSettingsGame) { game in
            BottleSettingsSheet(store: store, game: game)
        }
        .sheet(item: $editingGame) { game in
            EditGameSheet(store: store, game: game)
        }
        .sheet(item: $exportingGame) { game in
            ExportRecipeSheet(store: store, game: game)
        }
        .gameDeleteConfirmation(game: $gamePendingDeletion, store: store)
    }

    private var libraryHeaderBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text("Your Games")
                    .font(.title2.bold())

                Text("\(filteredGames.count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }

            if availableFilters.count > 1 {
                HStack(spacing: 6) {
                    ForEach(availableFilters) { filter in
                        let selected = activeFilter == filter
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                activeFilter = filter
                            }
                        } label: {
                            Text(filter.rawValue)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search games...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($isSearchFocused)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: 224)
            .background(Color.primary.opacity(0.07), in: Capsule())
            .overlay(
                Capsule()
                    .stroke(isSearchFocused ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: 1)
            )
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.45)
        }
    }

    private var activeSessionsStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("ACTIVE SESSIONS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                Text("\(store.runningGameIds.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.16), in: Capsule())
                    .foregroundStyle(.green)

                Spacer()
            }

            VStack(spacing: 8) {
                ForEach(store.games.filter { store.runningGameIds.contains($0.gameId) }) { activeGame in
                    let isStopping = store.stoppingGameIds.contains(activeGame.gameId)
                    HStack(spacing: 12) {
                        Circle()
                            .fill(isStopping ? Color.orange : Color.green)
                            .frame(width: 8, height: 8)

                        Text(activeGame.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if isStopping {
                            Text("Shutting down...")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if let sample = store.liveTelemetry[activeGame.gameId] {
                            HStack(spacing: 6) {
                                TelemetryPill(label: "PID \(sample.pid)")
                                TelemetryPill(label: String(format: "%.0f MB", sample.physicalFootprintMb))
                                TelemetryPill(label: String(format: "%.0fs", sample.elapsedSeconds))
                            }
                            .help(String(format: "Peak unified RAM: %.1f MB", sample.peakPhysicalFootprintMb))
                        } else {
                            TelemetryPill(label: "Running")
                        }

                        Spacer()

                        Button("Inspector") {
                            selectedDetailGameId = activeGame.gameId
                        }
                        .controlSize(.small)
                        .help("Open details and live stats for \(activeGame.title)")

                        Button(role: .destructive) {
                            store.stopGame(activeGame)
                        } label: {
                            if isStopping {
                                HStack(spacing: 5) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text("Stopping...")
                                }
                            } else {
                                Text("Stop & Reap")
                            }
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(isStopping ? .orange : .red)
                        .disabled(isStopping)
                        .help(isStopping ? "Reaping Wine processes and shutting down the bottle" : "Terminate \(activeGame.title) and cleanly shut down wineserver")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.green.opacity(0.28), lineWidth: 1)
        )
    }
}

private struct TelemetryPill: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

private struct GameGridCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let game: GameProfile
    let bottle: BottleConfig?
    let advancedMode: Bool
    let isRunning: Bool
    let isStopping: Bool
    let canLaunch: Bool
    let sample: ProcessTelemetrySnapshot?
    let exportedAppURLs: [URL]
    let onOpenDetail: () -> Void
    let onToggleRun: () -> Void
    let onOpenBottleSettings: () -> Void
    let onEditGame: () -> Void
    let onExportRecipe: () -> Void
    let onExportApp: () -> Void
    let onRevealApp: () -> Void
    let onRemoveApp: () -> Void
    let onForceKillBottle: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    private var isRetinaHiDPI: Bool {
        guard let bottle else { return false }
        return bottle.displayConfig.retinaMode && bottle.displayConfig.dpi >= 144
    }

    private var consumerSubtitle: String {
        if isStopping { return "Stopping..." }
        if isRunning { return "Playing now" }
        if !exportedAppURLs.isEmpty { return "Ready · Shortcut installed" }
        return "Ready to play"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                Button(action: onOpenDetail) {
                    GameArtworkBanner(
                        game: game,
                        cornerRadius: 0,
                        iconSize: 76,
                        showCenteredIcon: true,
                        isHovered: isHovered
                    )
                    .frame(height: 152)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    if advancedMode, isRunning, !isStopping, let sample {
                        Text("\(Int(sample.physicalFootprintMb)) MB")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    } else if game.latestBenchmark?.status == .verifiedGold {
                        Label("Verified", systemImage: "checkmark.seal.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.green)
                    }

                    Spacer()

                    if isRunning && !isStopping {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(.white)
                                .frame(width: 5, height: 5)
                            Text("Playing")
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.9), in: Capsule())
                        .foregroundStyle(.white)
                    } else if isStopping {
                        Text("Stopping")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.9), in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Menu {
                        shortcutAndDetailMenuItems
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(.ultraThinMaterial.opacity(0.85), in: Circle())
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(0.22), lineWidth: 0.75)
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Game actions, customization, and sharing")
                }
                .padding(10)
            }
            .frame(height: 152)
            .clipped()

            HStack(alignment: .center, spacing: 10) {
                Button(action: onOpenDetail) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(game.title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(game.title)

                        if advancedMode {
                            HStack(spacing: 6) {
                                Text(game.graphicsRoute.backend.shortDisplayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                if isRetinaHiDPI {
                                    Text("Retina")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                        .fixedSize()
                                } else if !exportedAppURLs.isEmpty {
                                    Image(systemName: "arrow.up.forward.app.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .help("Exported .app shortcut installed")
                                }
                            }
                        } else {
                            Text(consumerSubtitle)
                                .font(.caption)
                                .foregroundStyle(isStopping ? .orange : (isRunning ? .green : .secondary))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: onToggleRun) {
                    if isStopping {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Label(isRunning ? "Stop" : "Play", systemImage: isRunning ? "stop.fill" : "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                }
                .controlSize(.regular)
                .buttonStyle(.borderedProminent)
                .tint(isStopping ? .orange : (isRunning ? .red : .accentColor))
                .disabled(isStopping || (!isRunning && !canLaunch))
                .fixedSize()
                .help(isStopping ? "Shutting down bottle and reaping Wine processes..." : (isRunning ? "Stop \(game.title) and reap Wine processes" : "Launch \(game.title)"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    isRunning
                        ? Color.green.opacity(0.65)
                        : (isHovered ? Color.primary.opacity(0.24) : Color.primary.opacity(0.10)),
                    lineWidth: isRunning ? 1.5 : 1
                )
        )
        .shadow(
            color: isRunning ? Color.green.opacity(0.18) : .black.opacity(isHovered ? 0.18 : 0.07),
            radius: isRunning ? 14 : (isHovered ? 14 : 6),
            y: isHovered ? 6 : 2
        )
        .scaleEffect(isHovered && !reduceMotion ? 1.015 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button(isRunning ? "Stop" : "Play") {
                onToggleRun()
            }
            shortcutAndDetailMenuItems
        }
        .help("Click to inspect \(game.title), or click Play to launch")
    }

    @ViewBuilder
    private var shortcutAndDetailMenuItems: some View {
        Button {
            onOpenDetail()
        } label: {
            Label("Open Details", systemImage: "info.circle")
        }
        Button {
            onEditGame()
        } label: {
            Label("Edit Title, Icon & Launch...", systemImage: "pencil")
        }
        if advancedMode {
            Button {
                onOpenBottleSettings()
            } label: {
                Label("Display & Bottle Settings...", systemImage: "slider.horizontal.3")
            }
            .disabled(isRunning)
        }
        Button {
            onExportRecipe()
        } label: {
            Label("Share / Export .notover...", systemImage: "square.and.arrow.up")
        }

        Divider()

        Button {
            onExportApp()
        } label: {
            Label(
                exportedAppURLs.isEmpty ? "Export .app Shortcut..." : "Re-export .app Shortcut...",
                systemImage: "arrow.up.forward.app"
            )
        }
        if !exportedAppURLs.isEmpty {
            Button {
                onRevealApp()
            } label: {
                Label("Reveal .app Shortcut", systemImage: "folder")
            }
            Button(role: .destructive) {
                onRemoveApp()
            } label: {
                Label("Remove .app Shortcut", systemImage: "trash.slash")
            }
        }

        if advancedMode {
            Divider()
            Button(role: .destructive) {
                onForceKillBottle()
            } label: {
                Label("Force Kill Wine Processes", systemImage: "xmark.octagon")
            }
        }

        Divider()
        Button(role: .destructive) {
            onDelete()
        } label: {
            Label("Remove Game...", systemImage: "trash")
        }
        .disabled(isRunning)
    }
}

extension View {
    /// Presents a two-choice confirmation dialog allowing users to remove a game entry
    /// while preserving its bottle and installed files, or delete an unshared bottle.
    func gameDeleteConfirmation(
        game: Binding<GameProfile?>,
        store: AppStore,
        onDeleted: (@MainActor () -> Void)? = nil
    ) -> some View {
        let targetGame = game.wrappedValue
        let isPresented = Binding<Bool>(
            get: { game.wrappedValue != nil },
            set: { presented in
                if !presented {
                    game.wrappedValue = nil
                }
            }
        )
        let otherGamesInBottle = targetGame.map { store.otherGamesCount(sharingBottleWith: $0) } ?? 0
        let titleText = targetGame.map { "Remove \"\($0.title)\"?" } ?? "Remove Game?"

        return confirmationDialog(titleText, isPresented: isPresented, titleVisibility: .visible) {
            if let targetGame {
                Button("Remove from Library Only (Keep Bottle & Files)") {
                    Task {
                        await store.deleteGame(targetGame, alsoDeleteBottle: false)
                        game.wrappedValue = nil
                        onDeleted?()
                    }
                }
                if otherGamesInBottle == 0 {
                    Button("Remove Game & Delete Bottle", role: .destructive) {
                        Task {
                            await store.deleteGame(targetGame, alsoDeleteBottle: true)
                            game.wrappedValue = nil
                            onDeleted?()
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    game.wrappedValue = nil
                }
            }
        } message: {
            if otherGamesInBottle > 0 {
                Text("This removes the library entry while keeping the shared APFS bottle and installed files intact for your other \(otherGamesInBottle) game entry(s).")
            } else {
                Text("Remove only the library entry to re-add or fix a wrong executable without reinstalling. Deleting the bottle erases drive_c inside NotOver's bottle directory.")
            }
        }
    }
}

extension GraphicsBackend {
    /// Concise user-facing graphics label for library cards and summaries.
    var shortDisplayName: String {
        switch self {
        case .dxmtD3d11: return "DXMT · Metal 4"
        case .dxvkD3d9: return "DXVK · Vulkan"
        case .d9mtD3d9: return "D9MT · Metal"
        case .vkd3dProtonD3d12: return "vkd3d-proton · D3D12"
        case .winevulkanPassthrough: return "Vulkan Passthrough"
        case .zinkOpengl: return "OpenGL · Zink"
        case .wined3dVulkan: return "WineD3D · Vulkan"
        case .gdiSoftware: return "Win32 / OpenGL"
        }
    }
}
