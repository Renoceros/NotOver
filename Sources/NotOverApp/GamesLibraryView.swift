import SwiftUI
import NotOverModels

/// Primary home library view displaying installed Windows games as a visual card grid.
struct GamesLibraryView: View {
    @Bindable var store: AppStore
    let onAddLocal: () -> Void
    let onRunInstaller: () -> Void
    let onAddSteamDepot: () -> Void

    @State private var searchText: String = ""
    @State private var bottleSettingsGame: GameProfile?
    @State private var editingGame: GameProfile?
    @State private var exportingGame: GameProfile?
    @State private var gamePendingDeletion: GameProfile?
    @State private var selectedDetailGameId: UUID?
    @State private var hoveredGameId: UUID?

    private let columns = [
        GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 18, alignment: .top)
    ]

    private var filteredGames: [GameProfile] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.games }
        return store.games.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.graphicsRoute.backend.shortDisplayName.localizedCaseInsensitiveContains(query)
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
                } else if filteredGames.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if !store.runningGameIds.isEmpty {
                                activeSessionsStrip
                            }

                            LazyVGrid(columns: columns, spacing: 18) {
                                ForEach(filteredGames) { game in
                                    let bottle = store.bottles.first { $0.bottleId == game.bottleId }
                                    GameGridCard(
                                        game: game,
                                        bottle: bottle,
                                        isRunning: store.runningGameIds.contains(game.gameId),
                                        isStopping: store.stoppingGameIds.contains(game.gameId),
                                        isHovered: hoveredGameId == game.gameId,
                                        canLaunch: !store.engines.isEmpty,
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
                                        onForceKillBottle: {
                                            store.forceStopBottleProcesses(bottleId: game.bottleId)
                                        },
                                        onDelete: {
                                            gamePendingDeletion = game
                                        }
                                    )
                                    .onHover { hovering in
                                        hoveredGameId = hovering ? game.gameId : (hoveredGameId == game.gameId ? nil : hoveredGameId)
                                    }
                                }
                            }
                        }
                        .padding(24)
                    }
                    .scrollEdgeEffectStyle(.soft, for: .top)
                }
            }
            .navigationTitle("Games")
            .searchable(text: $searchText, placement: .toolbar, prompt: "Search games")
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

    private var activeSessionsStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(store.games.filter { store.runningGameIds.contains($0.gameId) }) { activeGame in
                let isStopping = store.stoppingGameIds.contains(activeGame.gameId)
                HStack(spacing: 12) {
                    if isStopping {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                    }
                    Text(activeGame.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isStopping {
                        Text("Shutting down bottle...")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if let sample = store.liveTelemetry[activeGame.gameId] {
                        Text(
                            String(
                                format: "Running · %.0f MB · %.0fs",
                                sample.physicalFootprintMb,
                                sample.elapsedSeconds
                            )
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    } else {
                        Text("Running")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Details") {
                        selectedDetailGameId = activeGame.gameId
                    }
                    .controlSize(.small)
                    .help("Open details and live stats for \(activeGame.title)")

                    Button(role: .destructive) {
                        store.stopGame(activeGame)
                    } label: {
                        if isStopping {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Shutting down...")
                            }
                        } else {
                            Label("Stop", systemImage: "stop.fill")
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(isStopping ? .orange : .red)
                    .disabled(isStopping)
                    .help(isStopping ? "Reaping Wine processes and shutting down the bottle" : "Terminate \(activeGame.title) and cleanly shut down wineserver")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.green.opacity(0.28), lineWidth: 1)
                )
            }
        }
    }
}

private struct GameGridCard: View {
    let game: GameProfile
    let bottle: BottleConfig?
    let isRunning: Bool
    let isStopping: Bool
    let isHovered: Bool
    let canLaunch: Bool
    let onOpenDetail: () -> Void
    let onToggleRun: () -> Void
    let onOpenBottleSettings: () -> Void
    let onEditGame: () -> Void
    let onExportRecipe: () -> Void
    let onExportApp: () -> Void
    let onForceKillBottle: () -> Void
    let onDelete: () -> Void

    private var isRetinaHiDPI: Bool {
        guard let bottle else { return false }
        return bottle.displayConfig.retinaMode && bottle.displayConfig.dpi >= 144
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Button(action: onOpenDetail) {
                    GameArtworkBanner(game: game, cornerRadius: 0, iconSize: 72)
                        .frame(height: 138)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .bottomLeading) {
                            LinearGradient(
                                colors: [.clear, Color.black.opacity(0.38)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 44)
                        }
                }
                .buttonStyle(.plain)

                VStack(alignment: .trailing) {
                    HStack(spacing: 6) {
                        if isStopping {
                            HStack(spacing: 4) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Shutting down")
                            }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.92), in: Capsule())
                            .foregroundStyle(.white)
                        } else if isRunning {
                            Text("Active")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.88), in: Capsule())
                                .foregroundStyle(.white)
                        }

                        Menu {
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
                            Button {
                                onOpenBottleSettings()
                            } label: {
                                Label("Display & Bottle Settings...", systemImage: "slider.horizontal.3")
                            }
                            .disabled(isRunning)
                            Button {
                                onExportRecipe()
                            } label: {
                                Label("Share / Export .notover...", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                onExportApp()
                            } label: {
                                Label("Export .app Shortcut", systemImage: "arrow.up.forward.app")
                            }
                            Button(role: .destructive) {
                                onForceKillBottle()
                            } label: {
                                Label("Force Kill Wine Processes", systemImage: "xmark.octagon")
                            }
                            Divider()
                            Button(role: .destructive) {
                                onDelete()
                            } label: {
                                Label("Remove Game...", systemImage: "trash")
                            }
                            .disabled(isRunning)
                        } label: {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.45))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Game actions, customization, and sharing")
                    }

                    Spacer()

                    Button(action: onToggleRun) {
                        if isStopping {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Shutting down...")
                            }
                            .font(.caption.weight(.semibold))
                        } else {
                            Label(isRunning ? "Stop" : "Play", systemImage: isRunning ? "stop.fill" : "play.fill")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.glassProminent)
                    .tint(isStopping ? .orange : (isRunning ? .red : .accentColor))
                    .disabled(isStopping || (!isRunning && !canLaunch))
                    .opacity(isHovered || isRunning || isStopping ? 1 : 0.92)
                    .contentShape(Capsule())
                    .help(isStopping ? "Shutting down bottle and reaping Wine processes..." : (isRunning ? "Stop \(game.title) and reap Wine processes" : "Launch \(game.title)"))
                }
                .padding(10)
                .zIndex(2)
            }
            .frame(height: 138)

            Button(action: onOpenDetail) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(game.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(game.title)

                    HStack(spacing: 6) {
                        Text(game.graphicsRoute.backend.shortDisplayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        if isRetinaHiDPI {
                            Text("Retina 2x")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                                .fixedSize()
                        } else if game.latestBenchmark?.status == .verifiedGold {
                            Text("Verified")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.14), in: Capsule())
                                .foregroundStyle(.green)
                                .fixedSize()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    isRunning ? Color.green.opacity(0.6) : (isHovered ? Color.primary.opacity(0.22) : Color.primary.opacity(0.1)),
                    lineWidth: isRunning ? 1.5 : 1
                )
        )
        .shadow(color: .black.opacity(isHovered ? 0.16 : 0.08), radius: isHovered ? 12 : 6, y: isHovered ? 5 : 2)
        .contextMenu {
            Button(isRunning ? "Stop" : "Play") {
                onToggleRun()
            }
            Button("Open Details") {
                onOpenDetail()
            }
            Button("Edit Title, Icon & Launch...") {
                onEditGame()
            }
            Button("Display & Bottle Settings...") {
                onOpenBottleSettings()
            }
            .disabled(isRunning)
            Button("Share / Export .notover...") {
                onExportRecipe()
            }
            Button("Export .app Shortcut") {
                onExportApp()
            }
            Button("Force Kill Wine Processes", role: .destructive) {
                onForceKillBottle()
            }
            Divider()
            Button("Remove Game...", role: .destructive) {
                onDelete()
            }
            .disabled(isRunning)
        }
        .help("Click to inspect \(game.title), or click Play to launch")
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
