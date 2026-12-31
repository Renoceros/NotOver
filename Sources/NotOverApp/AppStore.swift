import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import NotOverBridges
import NotOverCore
import NotOverModels
import NotOverPE
import NotOverRuntime

@MainActor
@Observable
public final class AppStore {
    public struct DiscoveredEngineItem: Identifiable, Sendable, Equatable {
        public let manifest: EngineManifest
        public let rootURL: URL
        public var id: String { manifest.engineId }
    }

    public enum InstallerBottleTarget: Sendable {
        case newBottle(name: String, engineId: String?, windowsVersion: WindowsVersion)
        case existingBottle(bottleId: UUID)
    }

    public struct InstallerRunOutcome: Sendable {
        public let bottle: BottleConfig
        public let prefixURL: URL
        public let exitCode: Int32
        public let cleanReap: Bool
        public let isInnoSetup: Bool
        public let hasInnoextractTool: Bool
        public let usedInnoextract: Bool
        public let newCandidates: [InstallerExecutableCandidate]
        public let allUserExecutables: [InstallerExecutableCandidate]

        public var failedWithoutExecutables: Bool {
            exitCode != 0 && newCandidates.isEmpty
        }
    }

    public let paths: AppPaths
    private let engineRegistry: EngineRegistryActor
    private let bottleService: BottleCloneService
    private let gameStore: GameCatalogStore
    private let supervisor: WineProcessSupervisor
    private let peInspector = PEBinaryInspector()
    private let graphicsRouter = GraphicsRouter()
    private let steamService = SteamIntegrationService()
    private let recipeService = NotOverRecipeService()

    public var games: [GameProfile] = []
    public var bottles: [BottleConfig] = []
    public var engines: [DiscoveredEngineItem] = []
    public var catalogEntries: [EngineCatalogEntry] = []
    public var steamApps: [InstalledSteamApp] = []

    public var selectedGameId: UUID?
    public var runningGameIds: Set<UUID> = []
    public var stoppingGameIds: Set<UUID> = []
    public var stoppingBottleIds: Set<UUID> = []
    private var pendingBottleTasks: [UUID: (token: UUID, task: Task<Void, Never>)] = [:]
    public var activeInstallerSessionId: UUID?
    public var pendingImportURL: URL?
    public var liveTelemetry: [UUID: ProcessTelemetrySnapshot] = [:]
    public var exportedAppShortcuts: [UUID: [URL]] = [:]
    public var consoleEntries: [LogEntry] = []
    public var isConsoleExpanded: Bool = true
    public var isBusy: Bool = false
    public var statusMessage: String?
    public var lastExportedAppURL: URL?
    public var errorMessage: String?

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        self.engineRegistry = EngineRegistryActor(paths: paths)
        self.bottleService = BottleCloneService(paths: paths)
        self.gameStore = GameCatalogStore(paths: paths)
        self.supervisor = WineProcessSupervisor()
    }

    public var selectedGame: GameProfile? {
        guard let selectedGameId else { return games.first }
        return games.first(where: { $0.gameId == selectedGameId }) ?? games.first
    }

    public func reloadAll() async {
        do {
            try paths.ensureDirectoriesExist()
            var discovered = try await engineRegistry.discoverEngines()
            if let bundledEnginesURL = Bundle.main.resourceURL?
                .appendingPathComponent("Engines", isDirectory: true),
               FileManager.default.fileExists(atPath: bundledEnginesURL.path) {
                let appPaths = self.paths
                let updatedEngines = try await Task.detached(priority: .userInitiated) {
                    try await EngineCatalogDownloader(paths: appPaths)
                        .installBundledEnginesIfNeeded(from: bundledEnginesURL)
                }.value
                if !updatedEngines.isEmpty && discovered.isEmpty {
                    statusMessage = "[ENGINE] Installed bundled engine '\(updatedEngines[0].manifest.engineId)'"
                }
                discovered = try await engineRegistry.discoverEngines()
            }
            self.engines = discovered.map { DiscoveredEngineItem(manifest: $0.manifest, rootURL: $0.rootURL) }
            self.bottles = try bottleService.listBottles()
            self.games = try await gameStore.listGames()
            GameIconCache.shared.clearMisses()
            self.steamApps = (try? steamService.discoverInstalledApps()) ?? []
            if selectedGameId == nil {
                selectedGameId = games.first?.gameId
            }
            refreshExportedAppShortcuts()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func inspectPreview(
        executableURL: URL,
        engineId: String? = nil
    ) throws -> (metadata: PEMetadata, suggestedRoute: GraphicsRoute?, sidecarRecipe: NotOverRecipe?) {
        let meta = try peInspector.inspect(executableURL: executableURL, scanCompanionDirectory: true)
        let preferredDefault = engines.first(where: { $0.manifest.translationProfile == .arm64ecFex }) ?? engines.first
        let selectedEngine = engineId.flatMap { id in engines.first(where: { $0.id == id }) } ?? preferredDefault
        let route = selectedEngine.map { graphicsRouter.resolveRoute(for: meta, engine: $0.manifest) }
        let sidecar = recipeService.detectSidecarRecipe(near: executableURL)
        return (meta, route, sidecar)
    }

    public func addGame(
        title: String,
        executableURL: URL,
        engineId: String? = nil,
        existingBottleId: UUID? = nil,
        steamAppId: Int? = nil,
        ladderRung: Int = 1,
        recipe: NotOverRecipe? = nil,
        iconData: Data? = nil,
        launchAfterAdd: Bool = false
    ) async {
        isBusy = true
        defer { isBusy = false }

        do {
            let cleanURL = executableURL.standardizedFileURL
            let metadata = try peInspector.inspect(executableURL: cleanURL, scanCompanionDirectory: true)

            let resolvedBottleId: UUID
            let resolvedEngineManifest: EngineManifest

            if let existingBottleId {
                var (loadedBottle, _, prefixURL) = try bottleService.loadBottle(id: existingBottleId)
                let stdPrefix = prefixURL.standardizedFileURL
                if try bottleService.ensureExecutableDirectoryMappedIfNeeded(
                    for: cleanURL,
                    bottle: &loadedBottle,
                    prefixURL: stdPrefix
                ) {
                    try bottleService.saveBottle(loadedBottle)
                }
                let (bottleEngine, bottleEngineRoot) = try await engineRegistry.engine(id: loadedBottle.engineId)
                if let template = recipe?.bottleTemplate {
                    loadedBottle = try await applyBottleTemplate(
                        template,
                        to: loadedBottle,
                        prefixURL: stdPrefix,
                        engine: bottleEngine,
                        engineRoot: bottleEngineRoot
                    )
                }
                resolvedBottleId = loadedBottle.bottleId
                resolvedEngineManifest = bottleEngine
            } else {
                let preferredEngineId = engineId ?? recipe?.bottleTemplate.preferredEngineId
                let enginePair: (manifest: EngineManifest, rootURL: URL)
                if let preferredEngineId, let matched = engines.first(where: { $0.id == preferredEngineId }) {
                    enginePair = (matched.manifest, matched.rootURL)
                } else {
                    enginePair = try await engineRegistry.defaultEngine()
                }

                let createdBottle = try bottleService.createBottle(
                    displayName: "\(title) Bottle",
                    engine: enginePair.manifest,
                    engineRootURL: enginePair.rootURL,
                    windowsVersion: recipe?.bottleTemplate.windowsVersion ?? .win10,
                    gameDirectoryToMap: BottleCloneService.inferGameRootDirectory(for: cleanURL)
                )
                if let template = recipe?.bottleTemplate {
                    _ = try await applyBottleTemplate(
                        template,
                        to: createdBottle.config,
                        prefixURL: createdBottle.prefixURL,
                        engine: enginePair.manifest,
                        engineRoot: enginePair.rootURL
                    )
                }
                resolvedBottleId = createdBottle.config.bottleId
                resolvedEngineManifest = enginePair.manifest
            }

            let resolvedAppId = steamAppId ?? recipe?.acquisition.steamAppId
            let steamIntegration = (resolvedAppId != nil)
                ? SteamIntegration(mode: .appidFileOnly, steamAppId: resolvedAppId)
                : SteamIntegration(mode: .none)

            let resolvedRoute: GraphicsRoute
            if let recipeRoute = recipe?.launchConfig.graphicsRoute {
                resolvedRoute = recipeRoute
            } else {
                resolvedRoute = graphicsRouter.resolveRoute(for: metadata, engine: resolvedEngineManifest)
            }

            let gameId = UUID()
            var customIconPath: String?
            if let iconData, !iconData.isEmpty {
                let iconURL = try recipeService.persistCustomIcon(iconData, for: gameId)
                customIconPath = iconURL.path
            }

            let profile = GameProfile(
                gameId: gameId,
                title: title,
                bottleId: resolvedBottleId,
                executablePath: cleanURL.path,
                workingDirectory: cleanURL.deletingLastPathComponent().path,
                customIconPath: customIconPath,
                launchArguments: recipe?.launchConfig.launchArguments ?? [],
                ladderRung: recipe?.ladderRung ?? ladderRung,
                peMetadata: metadata,
                graphicsRoute: resolvedRoute,
                steamIntegration: steamIntegration,
                environmentOverrides: recipe?.launchConfig.environmentOverrides
            )

            try await gameStore.saveGame(profile)
            GameIconCache.shared.invalidate(gameId: gameId)
            await reloadAll()
            selectedGameId = profile.gameId
            statusMessage = "[ADDED] '\(title)' provisioned via APFS CoW (\(resolvedRoute.backend.rawValue))."

            if launchAfterAdd {
                launchGame(profile)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func resolveInstallerBottle(
        target: InstallerBottleTarget
    ) async throws -> (bottle: BottleConfig, prefixURL: URL, engine: EngineManifest, engineRootURL: URL) {
        switch target {
        case let .newBottle(name, engineId, windowsVersion):
            let engine: EngineManifest
            let engineRootURL: URL
            if let engineId, let matched = engines.first(where: { $0.id == engineId }) {
                (engine, engineRootURL) = (matched.manifest, matched.rootURL)
            } else {
                (engine, engineRootURL) = try await engineRegistry.defaultEngine()
            }
            let created = try bottleService.createBottle(
                displayName: name,
                engine: engine,
                engineRootURL: engineRootURL,
                windowsVersion: windowsVersion
            )
            return (created.config, created.prefixURL, engine, engineRootURL)

        case let .existingBottle(bottleId):
            let loaded = try bottleService.loadBottle(id: bottleId)
            let (engine, engineRootURL) = try await engineRegistry.engine(id: loaded.config.engineId)
            return (loaded.config, loaded.prefixURL, engine, engineRootURL)
        }
    }

    public func runGameInstaller(
        installerURL: URL,
        arguments: [String],
        target: InstallerBottleTarget,
        preferredTitle: String? = nil
    ) async throws -> InstallerRunOutcome {
        try await runGameInstallerSequence(
            installerURLs: [installerURL],
            perStepArguments: [arguments],
            target: target,
            preferredTitle: preferredTitle
        )
    }

    /// Runs one or more Windows installers in sequence inside the same isolated bottle before diffing `drive_c`.
    public func runGameInstallerSequence(
        installerURLs: [URL],
        perStepArguments: [[String]] = [],
        target: InstallerBottleTarget,
        preferredTitle: String? = nil
    ) async throws -> InstallerRunOutcome {
        guard !installerURLs.isEmpty else {
            throw NotOverError.configurationInvalid(reason: "No installer executables were provided.")
        }

        isBusy = true
        isConsoleExpanded = true
        consoleEntries.removeAll()
        errorMessage = nil
        defer {
            self.isBusy = false
            self.activeInstallerSessionId = nil
        }

        let installerService = GameInstallerService(paths: paths)
        var (bottle, prefixURL, engine, engineRootURL) = try await resolveInstallerBottle(target: target)
        _ = try? bottleService.syncExternalVolumesIfNeeded(bottle: &bottle, prefixURL: prefixURL)

        if let vcSyncPlan = try? RegistrySynthesizer().prepareBottleRegistrySyncLaunchPlanIfNeeded(
            for: bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRootURL
        ) {
            _ = try? await supervisor.execute(plan: vcSyncPlan)
        }

        let preSnapshot = installerService.snapshotDriveCExecutables(prefixURL: prefixURL)
        let ts = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let logURL = paths.logsDirURL.appendingPathComponent("\(ts)-installer-\(bottle.bottleId.uuidString).log")
        let logBuffer = LogRingBuffer(capacity: 2000, logFileURL: logURL)
        let forwardTask = Task { @MainActor in
            for await entry in await logBuffer.subscribe() {
                self.appendConsoleEntry(entry)
            }
        }

        var lastExitCode: Int32 = 0
        var allCleanReap = true

        for (index, rawURL) in installerURLs.enumerated() {
            let stepURL = rawURL.standardizedFileURL
            let stepArgs = index < perStepArguments.count ? perStepArguments[index] : (perStepArguments.first ?? [])
            let prepared = try installerService.synthesizeInstallerLaunchPlan(
                installerURL: stepURL,
                additionalArguments: stepArgs,
                bottle: &bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL,
                bottleService: bottleService
            )
            bottle.installerRecord = BottleInstallerRecord(
                installerPath: stepURL.path,
                installerFileName: stepURL.lastPathComponent,
                installerArguments: stepArgs.isEmpty ? nil : stepArgs,
                usedInnoextract: false
            )
            try bottleService.saveBottle(bottle)

            activeInstallerSessionId = prepared.plan.gameId
            let stepPrefix = installerURLs.count > 1 ? "Step \(index + 1)/\(installerURLs.count): " : ""
            statusMessage = "[INSTALLER] \(stepPrefix)Running '\(stepURL.lastPathComponent)' inside '\(bottle.displayName)'..."
            await logBuffer.append(
                source: .supervisor,
                line: "[INSTALLER] \(stepPrefix)\(stepURL.lastPathComponent)"
            )

            let stepSummary: ProcessExitSummary
            do {
                stepSummary = try await supervisor.execute(plan: prepared.plan, logBuffer: logBuffer)
            } catch {
                if prepared.mappedTemporaryInstallerDrive {
                    try? installerService.cleanupTemporaryInstallerDriveMapping(
                        bottle: &bottle,
                        prefixURL: prefixURL,
                        bottleService: bottleService
                    )
                }
                await logBuffer.finishAllStreams()
                _ = await forwardTask.value
                errorMessage = error.localizedDescription
                throw error
            }

            if prepared.mappedTemporaryInstallerDrive {
                try? installerService.cleanupTemporaryInstallerDriveMapping(
                    bottle: &bottle,
                    prefixURL: prefixURL,
                    bottleService: bottleService
                )
            }

            lastExitCode = stepSummary.exitCode
            allCleanReap = allCleanReap && stepSummary.reaperCleanShutdown
            if stepSummary.exitCode != 0 {
                break
            }
        }

        await logBuffer.finishAllStreams()
        _ = await forwardTask.value

        let lastURL = installerURLs.last!.standardizedFileURL
        let newCandidates = installerService.diffAndRankNewExecutables(
            before: preSnapshot,
            in: prefixURL,
            installerURL: lastURL,
            preferredTitle: preferredTitle
        )
        let allUserExecutables = installerService.discoverAllUserExecutables(
            in: prefixURL,
            installerURL: lastURL,
            preferredTitle: preferredTitle
        )

        await reloadAll()
        statusMessage = "[INSTALLER] Finished \(installerURLs.count) installer step(s) (exit=\(lastExitCode), \(newCandidates.count) new exe(s))."
        return InstallerRunOutcome(
            bottle: bottle,
            prefixURL: prefixURL,
            exitCode: lastExitCode,
            cleanReap: allCleanReap,
            isInnoSetup: installerURLs.allSatisfy { installerService.isInnoSetupInstaller(installerURL: $0) },
            hasInnoextractTool: GameInstallerService.findInnoextractExecutable() != nil,
            usedInnoextract: false,
            newCandidates: newCandidates,
            allUserExecutables: allUserExecutables
        )
    }

    public func extractInnoSetupInstaller(
        installerURL: URL,
        target: InstallerBottleTarget,
        installFolderName: String,
        preferredTitle: String? = nil
    ) async throws -> InstallerRunOutcome {
        try await extractInnoSetupInstallerSequence(
            installerURLs: [installerURL],
            target: target,
            installFolderName: installFolderName,
            preferredTitle: preferredTitle
        )
    }

    /// Unpacks one or more Inno Setup installers sequentially into the same game directory inside one bottle.
    public func extractInnoSetupInstallerSequence(
        installerURLs: [URL],
        target: InstallerBottleTarget,
        installFolderName: String,
        preferredTitle: String? = nil
    ) async throws -> InstallerRunOutcome {
        guard !installerURLs.isEmpty else {
            throw NotOverError.configurationInvalid(reason: "No installer executables were provided.")
        }
        guard let innoextractURL = GameInstallerService.findInnoextractExecutable() else {
            throw NotOverError.configurationInvalid(
                reason: "Open-source 'innoextract' is not installed. Run 'brew install innoextract' and retry."
            )
        }

        isBusy = true
        isConsoleExpanded = true
        consoleEntries.removeAll()
        errorMessage = nil
        defer { self.isBusy = false }

        let installerService = GameInstallerService(paths: paths)
        var (bottle, prefixURL, _, _) = try await resolveInstallerBottle(target: target)
        _ = try? bottleService.syncExternalVolumesIfNeeded(bottle: &bottle, prefixURL: prefixURL)

        let preSnapshot = installerService.snapshotDriveCExecutables(prefixURL: prefixURL)
        let destDir = try installerService.defaultInstallTargetDirectory(
            prefixURL: prefixURL,
            title: installFolderName
        )

        let ts = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let logURL = paths.logsDirURL.appendingPathComponent("\(ts)-innoextract-\(bottle.bottleId.uuidString).log")
        let logBuffer = LogRingBuffer(capacity: 2000, logFileURL: logURL)
        let forwardTask = Task { @MainActor in
            for await entry in await logBuffer.subscribe() {
                self.appendConsoleEntry(entry)
            }
        }

        var lastExitCode: Int32 = 0
        for (index, rawURL) in installerURLs.enumerated() {
            let stepURL = rawURL.standardizedFileURL
            bottle.installerRecord = BottleInstallerRecord(
                installerPath: stepURL.path,
                installerFileName: stepURL.lastPathComponent,
                installerArguments: nil,
                usedInnoextract: true
            )
            try bottleService.saveBottle(bottle)

            let stepPrefix = installerURLs.count > 1 ? "Step \(index + 1)/\(installerURLs.count): " : ""
            statusMessage = "[INNOEXTRACT] \(stepPrefix)Unpacking '\(stepURL.lastPathComponent)' into '\(destDir.lastPathComponent)'..."
            await logBuffer.append(
                source: .supervisor,
                line: "[INNOEXTRACT] \(stepPrefix)\(innoextractURL.path) -g -m -d \"\(destDir.path)\" \"\(stepURL.path)\""
            )

            let exitCode = try await installerService.runInnoextract(
                installerURL: stepURL,
                destinationDirectoryURL: destDir,
                innoextractURL: innoextractURL,
                onOutputLine: { line in
                    Task {
                        await logBuffer.append(source: .stdout, line: line)
                    }
                }
            )
            await logBuffer.append(source: .supervisor, line: "[INNOEXTRACT] \(stepPrefix)Exited with code \(exitCode)")
            lastExitCode = exitCode
            if exitCode != 0 {
                break
            }
        }

        await logBuffer.finishAllStreams()
        _ = await forwardTask.value

        let lastURL = installerURLs.last!.standardizedFileURL
        let newCandidates = installerService.diffAndRankNewExecutables(
            before: preSnapshot,
            in: prefixURL,
            installerURL: lastURL,
            preferredTitle: preferredTitle
        )
        let allUserExecutables = installerService.discoverAllUserExecutables(
            in: prefixURL,
            installerURL: lastURL,
            preferredTitle: preferredTitle
        )

        await reloadAll()
        statusMessage = "[INNOEXTRACT] Unpacked \(installerURLs.count) step(s) (exit=\(lastExitCode), \(newCandidates.count) new exe(s))."
        return InstallerRunOutcome(
            bottle: bottle,
            prefixURL: prefixURL,
            exitCode: lastExitCode,
            cleanReap: true,
            isInnoSetup: true,
            hasInnoextractTool: true,
            usedInnoextract: true,
            newCandidates: newCandidates,
            allUserExecutables: allUserExecutables
        )
    }

    public func stopActiveInstaller() {
        guard let sessionId = activeInstallerSessionId else { return }
        Task {
            await supervisor.stop(gameId: sessionId)
        }
    }

    public func discoverBottleExecutables(
        bottleId: UUID,
        preferredTitle: String? = nil
    ) -> (prefixURL: URL, candidates: [InstallerExecutableCandidate])? {
        guard let (bottle, _, prefixURL) = try? bottleService.loadBottle(id: bottleId) else {
            return nil
        }
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let scopedMappedDirs: [URL] = (bottle.driveMappings ?? [:])
            .values
            .map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            .filter { url in
                let p = url.path
                return p != "/" && p != homePath && !p.hasPrefix("/Volumes/")
            }
        let candidates = GameInstallerService(paths: paths).discoverAllUserExecutables(
            in: prefixURL,
            additionalMappedDirectories: scopedMappedDirs,
            preferredTitle: preferredTitle
        )
        return (prefixURL, candidates)
    }

    public func updateGame(_ updated: GameProfile) async {
        do {
            try await gameStore.saveGame(updated)
            await reloadAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func otherGamesCount(sharingBottleWith game: GameProfile) -> Int {
        games.count { $0.gameId != game.gameId && $0.bottleId == game.bottleId }
    }

    public func deleteGame(_ game: GameProfile, alsoDeleteBottle: Bool) async {
        do {
            try await gameStore.deleteGame(id: game.gameId)
            let sharedWithOtherGames = otherGamesCount(sharingBottleWith: game) > 0
            if alsoDeleteBottle && !sharedWithOtherGames {
                try? bottleService.deleteBottle(id: game.bottleId)
                removeAppShortcuts(for: game, silent: true)
            }
            if selectedGameId == game.gameId {
                selectedGameId = nil
            }
            await reloadAll()
            if alsoDeleteBottle && !sharedWithOtherGames {
                statusMessage = "[DELETED] Removed '\(game.title)' and its bottle."
            } else if alsoDeleteBottle && sharedWithOtherGames {
                statusMessage = "[REMOVED] Removed '\(game.title)'; kept shared bottle for remaining game entries."
            } else {
                statusMessage = "[REMOVED] Removed '\(game.title)' from library (bottle and installed files kept)."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func currentWindowDisplayId() -> UInt32? {
        let appWindowScreen = NSApp.keyWindow?.screen
            ?? NSApp.mainWindow?.screen
            ?? NSApp.orderedWindows.first(where: { $0.isVisible && !$0.isMiniaturized })?.screen
        let pointerScreen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        let screen = appWindowScreen ?? pointerScreen ?? NSScreen.main
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return number.uint32Value
    }

    public func connectedDisplays() -> [(id: UInt32, name: String)] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return (id: number.uint32Value, name: screen.localizedName)
        }
    }

    public func synthesizePreviewPlan(for game: GameProfile) -> LaunchPlan? {
        guard let (bottle, _, prefixURL) = try? bottleService.loadBottle(id: game.bottleId),
              let engineItem = engines.first(where: { $0.id == bottle.engineId }) else {
            return nil
        }
        return try? EnvironmentSynthesizer(paths: paths).synthesizeLaunchPlan(
            game: game,
            bottle: bottle,
            prefixURL: prefixURL,
            engine: engineItem.manifest,
            engineRootURL: engineItem.rootURL,
            preferredDisplayId: currentWindowDisplayId()
        )
    }

    public func launchGame(_ game: GameProfile) {
        guard !runningGameIds.contains(game.gameId) else { return }
        let launchDisplayId = currentWindowDisplayId()
        runningGameIds.insert(game.gameId)
        isConsoleExpanded = true
        consoleEntries.removeAll()
        errorMessage = nil
        statusMessage = "[RUNNING] Launching '\(game.title)'..."

        let currentPaths = self.paths
        let currentBottleService = self.bottleService
        let currentEngineRegistry = self.engineRegistry
        let currentSupervisor = self.supervisor
        let currentGameStore = self.gameStore

        Task {
            do {
                if let pending = self.pendingBottleTasks[game.bottleId] {
                    self.statusMessage = "[WAITING] Finishing bottle configuration before launching '\(game.title)'..."
                    await pending.task.value
                }
                var (bottle, _, prefixURL) = try currentBottleService.loadBottle(id: game.bottleId)
                let exeURL = URL(fileURLWithPath: game.executablePath).standardizedFileURL
                guard FileManager.default.fileExists(atPath: exeURL.path) else {
                    throw NotOverError.configurationInvalid(
                        reason: "Executable not found at '\(exeURL.path)'. If it lives on a portable SSD, connect the drive first."
                    )
                }
                if (try? currentBottleService.ensureExecutableDirectoryMappedIfNeeded(
                    for: exeURL,
                    bottle: &bottle,
                    prefixURL: prefixURL
                )) == true {
                    try? currentBottleService.saveBottle(bottle)
                }

                let (engine, engineRootURL) = try await currentEngineRegistry.engine(id: bottle.engineId)
                var activeGame = game
                if let refreshedGame = self.graphicsRouter.refreshProfileIfNeeded(activeGame, engine: engine) {
                    activeGame = refreshedGame
                    try? await currentGameStore.saveGame(refreshedGame)
                }

                let plan = try EnvironmentSynthesizer(paths: currentPaths).synthesizeLaunchPlan(
                    game: activeGame,
                    bottle: bottle,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRootURL,
                    preferredDisplayId: launchDisplayId
                )

                let resolvedEngine = engine.resolvedPaths(rootDirectory: engineRootURL)
                _ = await currentSupervisor.reapOrphanedPrefixIfIdle(
                    wineserverURL: resolvedEngine.wineserverBinaryURL,
                    prefixURL: prefixURL,
                    baseEnvironment: plan.environment
                )
                if let vcSyncPlan = try? RegistrySynthesizer().prepareBottleRegistrySyncLaunchPlanIfNeeded(
                    for: bottle,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRootURL
                ) {
                    _ = try? await currentSupervisor.execute(plan: vcSyncPlan)
                }

                let ts = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                let logURL = currentPaths.logsDirURL.appendingPathComponent("\(ts)-\(game.gameId.uuidString).log")
                let logBuffer = LogRingBuffer(capacity: 2000, logFileURL: logURL)

                let logForwardTask = Task { @MainActor in
                    for await entry in await logBuffer.subscribe() {
                        self.appendConsoleEntry(entry)
                    }
                }

                let gameId = game.gameId
                let summary = try await currentSupervisor.execute(
                    plan: plan,
                    logBuffer: logBuffer,
                    onTelemetry: { sample in
                        await MainActor.run {
                            self.liveTelemetry[gameId] = sample
                        }
                    }
                )
                _ = await logForwardTask.value

                var refreshed = activeGame
                refreshed.latestBenchmark = BenchmarkRecord(
                    recordedAtUtc: ISO8601DateFormatter().string(from: Date()),
                    coldLaunchMs: summary.wallClockDurationMs,
                    peakRssMb: summary.peakFootprintMb,
                    cleanShutdownVerified: summary.reaperCleanShutdown,
                    status: (summary.exitCode == 0 && summary.reaperCleanShutdown) ? .verifiedGold : .crashes
                )
                try? await currentGameStore.saveGame(refreshed)

                self.runningGameIds.remove(game.gameId)
                self.stoppingGameIds.remove(game.gameId)
                self.stoppingBottleIds.remove(game.bottleId)
                self.liveTelemetry.removeValue(forKey: game.gameId)
                await self.reloadAll()
                self.statusMessage = "[EXITED] '\(game.title)' code=\(summary.exitCode) peak=\(String(format: "%.1f", summary.peakFootprintMb))MB cleanReap=\(summary.reaperCleanShutdown)"
            } catch {
                self.runningGameIds.remove(game.gameId)
                self.stoppingGameIds.remove(game.gameId)
                self.stoppingBottleIds.remove(game.bottleId)
                self.liveTelemetry.removeValue(forKey: game.gameId)
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func stopGame(_ game: GameProfile) {
        guard !stoppingGameIds.contains(game.gameId) else { return }
        stoppingGameIds.insert(game.gameId)
        stoppingBottleIds.insert(game.bottleId)
        statusMessage = "[STOPPING] Shutting down '\(game.title)' and reaping Wine processes..."
        Task {
            defer {
                self.stoppingGameIds.remove(game.gameId)
                self.stoppingBottleIds.remove(game.bottleId)
            }
            await supervisor.stop(gameId: game.gameId)
            if self.runningGameIds.contains(game.gameId),
               let (bottle, _, prefixURL) = try? bottleService.loadBottle(id: game.bottleId) {
                let wineserverURL: URL
                if let pair = try? await engineRegistry.engine(id: bottle.engineId) {
                    wineserverURL = pair.manifest.resolvedPaths(rootDirectory: pair.rootURL).wineserverBinaryURL
                } else {
                    wineserverURL = URL(fileURLWithPath: "/usr/bin/false")
                }
                _ = await supervisor.reapPrefix(wineserverURL: wineserverURL, prefixURL: prefixURL)
                self.runningGameIds.remove(game.gameId)
                self.liveTelemetry.removeValue(forKey: game.gameId)
            }
        }
    }

    public func forceStopBottleProcesses(bottleId: UUID) {
        guard !stoppingBottleIds.contains(bottleId) else { return }
        let linkedGames = games.filter { $0.bottleId == bottleId }
        stoppingBottleIds.insert(bottleId)
        for linked in linkedGames {
            stoppingGameIds.insert(linked.gameId)
        }
        isBusy = true
        statusMessage = "[REAPER] Shutting down all Wine processes for bottle..."
        Task {
            defer {
                self.isBusy = false
                self.stoppingBottleIds.remove(bottleId)
                for linked in linkedGames {
                    self.stoppingGameIds.remove(linked.gameId)
                }
            }
            do {
                let (bottle, _, prefixURL) = try bottleService.loadBottle(id: bottleId)
                for linked in linkedGames {
                    await supervisor.stop(gameId: linked.gameId)
                }

                let wineserverURL: URL
                if let pair = try? await engineRegistry.engine(id: bottle.engineId) {
                    wineserverURL = pair.manifest.resolvedPaths(rootDirectory: pair.rootURL).wineserverBinaryURL
                } else {
                    wineserverURL = URL(fileURLWithPath: "/usr/bin/false")
                }

                let clean = await supervisor.reapPrefix(
                    wineserverURL: wineserverURL,
                    prefixURL: prefixURL
                )
                for linked in linkedGames {
                    runningGameIds.remove(linked.gameId)
                    liveTelemetry.removeValue(forKey: linked.gameId)
                }
                statusMessage = clean
                    ? "[REAPER] Cleaned all Wine processes in '\(bottle.displayName)'."
                    : "[REAPER] Attempted Wine process cleanup for '\(bottle.displayName)'."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func installSteamWindowsDepot(
        appId: Int,
        title: String,
        ladderRung: Int,
        existingBottleId: UUID? = nil,
        engineId: String? = nil,
        recipe: NotOverRecipe? = nil,
        iconData: Data? = nil,
        launchAfterInstall: Bool = false
    ) {
        isBusy = true
        isConsoleExpanded = true
        consoleEntries.removeAll()
        errorMessage = nil
        statusMessage = "[STEAM] Starting DepotDownloader QR session for AppID \(appId)..."

        Task {
            defer { self.isBusy = false }
            let logBuffer = LogRingBuffer(capacity: 2000)
            let forwardTask = Task { @MainActor in
                for await entry in await logBuffer.subscribe() {
                    self.appendConsoleEntry(entry)
                }
            }

            var createdBottleId: UUID?
            do {
                let effectiveTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let bottleTarget: InstallerBottleTarget
                if let existingBottleId {
                    bottleTarget = .existingBottle(bottleId: existingBottleId)
                } else {
                    let preferredEngine = engineId ?? recipe?.bottleTemplate.preferredEngineId
                    let bottleName = effectiveTitle.isEmpty ? "Steam App \(appId) Bottle" : "\(effectiveTitle) Bottle"
                    bottleTarget = .newBottle(
                        name: bottleName,
                        engineId: preferredEngine,
                        windowsVersion: recipe?.bottleTemplate.windowsVersion ?? .win10
                    )
                }

                let resolved = try await resolveInstallerBottle(target: bottleTarget)
                if existingBottleId == nil {
                    createdBottleId = resolved.bottle.bottleId
                }

                let driveCURL = resolved.prefixURL.standardizedFileURL
                    .appendingPathComponent("drive_c", isDirectory: true)
                let destDir = driveCURL
                    .appendingPathComponent("Games", isDirectory: true)
                    .appendingPathComponent("steam-\(appId)", isDirectory: true)
                    .standardizedFileURL
                try paths.validateContainment(candidateURL: destDir, inside: driveCURL)

                let installer = SteamDepotInstaller()
                let exes = try await installer.downloadWindowsDepot(
                    appId: appId,
                    destinationDirectoryURL: destDir,
                    authMode: .qrCode,
                    logBuffer: logBuffer
                )
                _ = await forwardTask.value

                let installerService = GameInstallerService(paths: paths)
                guard let chosenExe = installerService.selectPrimaryExecutable(
                    from: exes,
                    relativeTo: destDir,
                    preferredTitle: effectiveTitle.isEmpty ? nil : effectiveTitle,
                    relativePathHint: recipe?.acquisition.relativeExecutablePath
                ) else {
                    if let createdBottleId {
                        try? bottleService.deleteBottle(id: createdBottleId)
                    }
                    self.errorMessage = "Depot downloaded to \(destDir.path), but no .exe binary was found."
                    return
                }

                let finalTitle = effectiveTitle.isEmpty
                    ? chosenExe.deletingPathExtension().lastPathComponent
                    : effectiveTitle

                await self.addGame(
                    title: finalTitle,
                    executableURL: chosenExe,
                    engineId: resolved.engine.engineId,
                    existingBottleId: resolved.bottle.bottleId,
                    steamAppId: appId,
                    ladderRung: ladderRung,
                    recipe: recipe,
                    iconData: iconData,
                    launchAfterAdd: launchAfterInstall
                )
            } catch {
                if let createdBottleId {
                    try? bottleService.deleteBottle(id: createdBottleId)
                }
                await logBuffer.finishAllStreams()
                _ = await forwardTask.value
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func updateBottleDriveMappings(bottleId: UUID, driveMappings: [String: String]) {
        do {
            var (loaded, _, _) = try bottleService.loadBottle(id: bottleId)
            loaded.driveMappings = driveMappings.isEmpty ? nil : driveMappings
            try bottleService.saveBottle(loaded)
            Task {
                await self.reloadAll()
                let list = driveMappings.keys.sorted().map { $0.uppercased() }.joined(separator: ", ")
                self.statusMessage = list.isEmpty
                    ? "[BOTTLE] Cleared external drive mounts for '\(loaded.displayName)'."
                    : "[BOTTLE] Mounted \(list) for '\(loaded.displayName)'."
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    public func saveAndApplyBottleConfig(_ updated: BottleConfig, syncRegistry: Bool = true) {
        if let index = bottles.firstIndex(where: { $0.bottleId == updated.bottleId }) {
            bottles[index] = updated
        }
        if !syncRegistry {
            do {
                try bottleService.saveBottle(updated)
                statusMessage = "[SAVED] Bottle QoL settings updated for '\(updated.displayName)'."
            } catch {
                self.errorMessage = error.localizedDescription
            }
            return
        }

        isBusy = true
        let currentBottleService = self.bottleService
        let currentRegistry = self.engineRegistry
        let currentSupervisor = self.supervisor
        let previous = pendingBottleTasks[updated.bottleId]
        let taskToken = UUID()
        let task = Task {
            if let previous {
                await previous.task.value
            }
            defer {
                self.isBusy = false
                if self.pendingBottleTasks[updated.bottleId]?.token == taskToken {
                    self.pendingBottleTasks.removeValue(forKey: updated.bottleId)
                }
            }
            do {
                try currentBottleService.saveBottle(updated)
                let (_, _, prefixURL) = try currentBottleService.loadBottle(id: updated.bottleId)
                _ = try RegistrySynthesizer().writeRegistryPatchFile(for: updated, inside: prefixURL)
                let (engine, engineRoot) = try await currentRegistry.engine(id: updated.engineId)
                let plan = RegistrySynthesizer().synthesizeApplyLaunchPlan(
                    for: updated,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRoot
                )
                _ = try await currentSupervisor.execute(plan: plan)
                await self.reloadAll()
                self.statusMessage = "[SAVED] Bottle settings & registry applied (DPI \(updated.displayConfig.dpi))."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        pendingBottleTasks[updated.bottleId] = (token: taskToken, task: task)
    }

    public func installVerb(_ verbId: String, into bottleId: UUID) {
        isBusy = true
        let currentBottleService = self.bottleService
        let currentRegistry = self.engineRegistry
        let currentSupervisor = self.supervisor
        let previous = pendingBottleTasks[bottleId]
        let taskToken = UUID()
        let task = Task {
            if let previous {
                await previous.task.value
            }
            defer {
                self.isBusy = false
                if self.pendingBottleTasks[bottleId]?.token == taskToken {
                    self.pendingBottleTasks.removeValue(forKey: bottleId)
                }
            }
            do {
                let installer = DependencyVerbInstaller()
                let spec = try installer.verb(id: verbId)
                var (bottle, _, prefixURL) = try currentBottleService.loadBottle(id: bottleId)
                let (engine, engineRoot) = try await currentRegistry.engine(id: bottle.engineId)
                let artifactURL = try await installer.ensureCachedArtifact(for: spec)
                let plan = installer.synthesizeVerbLaunchPlan(
                    spec: spec,
                    artifactURL: artifactURL,
                    bottle: bottle,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRoot
                )
                let summary = try await currentSupervisor.execute(plan: plan)
                if summary.exitCode == 0 && !bottle.installedVerbs.contains(verbId) {
                    bottle.installedVerbs.append(verbId)
                    try currentBottleService.saveBottle(bottle)
                }
                await self.reloadAll()
                self.statusMessage = "[VERB] '\(verbId)' exited \(summary.exitCode)."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
        pendingBottleTasks[bottleId] = (token: taskToken, task: task)
    }

    public func purgeShaderVault() {
        do {
            try ShaderVaultManager(paths: paths).purgeAll()
            statusMessage = "[VAULT] Purged global ShaderVault caches."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func exportAppShortcut(for game: GameProfile) {
        let cliURL = resolveNotoverCLIURL()
        guard FileManager.default.isExecutableFile(atPath: cliURL.path) else {
            errorMessage = "Could not locate the bundled 'notover' CLI binary next to NotOver.app."
            return
        }

        let fm = FileManager.default
        let lastDirKey = "notover.lastAppExportDirectory"
        var initialDir: URL
        if let savedPath = UserDefaults.standard.string(forKey: lastDirKey),
           URL(fileURLWithPath: savedPath).lastPathComponent != "NotOver Games",
           fm.fileExists(atPath: savedPath),
           fm.isWritableFile(atPath: savedPath) {
            initialDir = URL(fileURLWithPath: savedPath, isDirectory: true)
        } else {
            if let savedPath = UserDefaults.standard.string(forKey: lastDirKey),
               URL(fileURLWithPath: savedPath).lastPathComponent == "NotOver Games" {
                UserDefaults.standard.removeObject(forKey: lastDirKey)
            }
            let preferred = AppTrampolineExporter.defaultExportDirectoryURL()
            if (try? fm.createDirectory(at: preferred, withIntermediateDirectories: true)) != nil,
               fm.isWritableFile(atPath: preferred.path) {
                initialDir = preferred
            } else {
                let fallback = AppTrampolineExporter.fallbackUserExportDirectoryURL()
                try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)
                initialDir = fallback
            }
        }

        let panel = NSSavePanel()
        panel.title = "Export Game Launcher (.app)"
        panel.message = "Choose where to save the macOS application shortcut for \(game.title)."
        panel.prompt = "Export"
        panel.allowedContentTypes = [.applicationBundle]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.directoryURL = initialDir
        panel.nameFieldStringValue = "\(AppTrampolineExporter.sanitizeAppBundleName(game.title)).app"

        guard panel.runModal() == .OK, let targetURL = panel.url else {
            return
        }

        do {
            let destDir = targetURL.deletingLastPathComponent()
            UserDefaults.standard.set(destDir.path, forKey: lastDirKey)

            let exportedURL = try AppTrampolineExporter().exportTrampoline(
                for: game,
                notoverCLIURL: cliURL,
                destinationDirectoryURL: destDir,
                bundleFileName: targetURL.lastPathComponent,
                iconPNGData: GameIconCache.shared.pngData(for: game),
                fallbackIconICNSURL: Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            )
            errorMessage = nil
            lastExportedAppURL = exportedURL
            statusMessage = "[EXPORTED] \(exportedURL.lastPathComponent) -> \(destDir.path)"
            refreshExportedAppShortcuts()
            NSWorkspace.shared.activateFileViewerSelecting([exportedURL])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func exportedAppURLs(for game: GameProfile) -> [URL] {
        (exportedAppShortcuts[game.gameId] ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func removeAppShortcuts(for game: GameProfile, silent: Bool = false) {
        let searchDirs = shortcutSearchDirectories()
        do {
            let removed = try AppTrampolineExporter().removeExportedTrampolines(
                for: game.gameId,
                searchDirectories: searchDirs,
                moveToTrash: true
            )
            if let last = lastExportedAppURL,
               removed.contains(where: { $0.standardizedFileURL.path == last.standardizedFileURL.path }) {
                lastExportedAppURL = nil
            }
            refreshExportedAppShortcuts()
            if !silent {
                if removed.isEmpty {
                    statusMessage = "[SHORTCUT] No exported .app shortcut found for '\(game.title)'."
                } else {
                    let names = removed.map(\.lastPathComponent).joined(separator: ", ")
                    statusMessage = "[REMOVED] Moved \(names) to Trash."
                }
            }
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func refreshExportedAppShortcuts() {
        let gameIds = games.map(\.gameId)
        let searchDirs = shortcutSearchDirectories()
        Task {
            let map = await Task.detached(priority: .utility) {
                let exporter = AppTrampolineExporter()
                var result: [UUID: [URL]] = [:]
                for id in gameIds {
                    let urls = exporter.findExportedTrampolines(for: id, searchDirectories: searchDirs)
                    if !urls.isEmpty {
                        result[id] = urls
                    }
                }
                return result
            }.value
            self.exportedAppShortcuts = map
        }
    }

    private func shortcutSearchDirectories() -> [URL] {
        var extra: [URL] = []
        if let savedPath = UserDefaults.standard.string(forKey: "notover.lastAppExportDirectory") {
            extra.append(URL(fileURLWithPath: savedPath, isDirectory: true))
        }
        if let lastURL = lastExportedAppURL {
            extra.append(lastURL.deletingLastPathComponent())
        }
        return AppTrampolineExporter.defaultSearchDirectories(extraDirectories: extra)
    }

    public func updateGameDetails(
        game: GameProfile,
        title: String,
        executableURL: URL,
        launchArguments: [String],
        environmentOverrides: [String: String],
        newIconURL: URL?,
        newIconData: Data? = nil,
        resetCustomIcon: Bool
    ) async {
        do {
            var updated = game
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                updated.title = trimmedTitle
            }

            let cleanExeURL = executableURL.standardizedFileURL
            if cleanExeURL.path != game.executablePath {
                updated.executablePath = cleanExeURL.path
                updated.workingDirectory = cleanExeURL.deletingLastPathComponent().path
                updated.peMetadata = try peInspector.inspect(executableURL: cleanExeURL, scanCompanionDirectory: true)
                if updated.graphicsRoute.selectionMode == .autoFromPe,
                   let (bottle, _, _) = try? bottleService.loadBottle(id: updated.bottleId),
                   let (engine, _) = try? await engineRegistry.engine(id: bottle.engineId) {
                    updated.graphicsRoute = graphicsRouter.resolveRoute(
                        for: updated.peMetadata,
                        engine: engine,
                        existingRoute: updated.graphicsRoute
                    )
                }
            }

            updated.launchArguments = launchArguments
            updated.environmentOverrides = environmentOverrides.isEmpty ? nil : environmentOverrides

            if resetCustomIcon {
                updated.customIconPath = nil
            } else if let newIconURL {
                let data = try Data(contentsOf: newIconURL)
                let savedIconURL = try recipeService.persistCustomIcon(
                    data,
                    for: game.gameId,
                    fileExtension: newIconURL.pathExtension
                )
                updated.customIconPath = savedIconURL.path
            } else if let newIconData {
                let savedIconURL = try recipeService.persistCustomIcon(
                    newIconData,
                    for: game.gameId,
                    fileExtension: "png"
                )
                updated.customIconPath = savedIconURL.path
            }

            try await gameStore.saveGame(updated)
            GameIconCache.shared.invalidate(gameId: game.gameId)
            await reloadAll()
            statusMessage = "[UPDATED] Saved details for '\(updated.title)'."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func synthesizeExportRecipe(
        for game: GameProfile,
        acquisitionKind: RecipeAcquisitionKind,
        downloadHintUrl: String?,
        installerFileName: String?,
        installerArguments: [String]?,
        preferInnoextract: Bool?,
        installerSteps: [RecipeInstallerStep]? = nil,
        childHints: [String]?,
        notes: String?
    ) -> NotOverRecipe {
        let preferredDefault = engines.first(where: { $0.manifest.translationProfile == .arm64ecFex }) ?? engines.first
        let bottle = bottles.first(where: { $0.bottleId == game.bottleId })
            ?? BottleConfig(displayName: "\(game.title) Bottle", engineId: preferredDefault?.id ?? "wine-11.23-arm64ec-fex-r1")
        return recipeService.synthesizeRecipe(
            from: game,
            bottle: bottle,
            acquisitionKind: acquisitionKind,
            downloadHintUrl: downloadHintUrl,
            installerFileName: installerFileName,
            installerArguments: installerArguments,
            preferInnoextract: preferInnoextract,
            installerSteps: installerSteps,
            supervisedChildProcessHints: childHints,
            notes: notes,
            includeIcon: GameIconCache.shared.icon(for: game) != nil
        )
    }

    public func resolveInstallerSuggestion(for game: GameProfile, bottle: BottleConfig) -> BottleInstallerRecord? {
        recipeService.discoverInstallerSource(for: bottle, gameTitle: game.title)
    }

    public func exportNotOverArchive(
        for game: GameProfile,
        recipe: NotOverRecipe,
        payloadSourceURLs: [URL],
        destinationURL: URL
    ) {
        isBusy = true
        statusMessage = "[EXPORT] Packaging '\(destinationURL.lastPathComponent)'..."
        let iconData = GameIconCache.shared.pngData(for: game)
        let currentRecipeService = self.recipeService
        Task {
            defer { self.isBusy = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try currentRecipeService.exportNotOverArchive(
                        recipe: recipe,
                        iconPNGData: iconData,
                        payloadSourceURLs: payloadSourceURLs,
                        to: destinationURL
                    )
                }.value
                self.statusMessage = "[EXPORTED] \(destinationURL.lastPathComponent)"
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func saveSidecarRecipeNextToExe(for game: GameProfile, recipe: NotOverRecipe) {
        do {
            let exeURL = URL(fileURLWithPath: game.executablePath)
            let destURL = recipeService.sidecarURL(nextTo: exeURL)
            var finalized = recipe
            if let iconData = GameIconCache.shared.pngData(for: game) {
                let sidecarIconURL = exeURL.deletingLastPathComponent()
                    .appendingPathComponent(NotOverRecipeService.iconFileName, isDirectory: false)
                try iconData.write(to: sidecarIconURL, options: .atomic)
                finalized.iconFileName = NotOverRecipeService.iconFileName
            } else {
                finalized.iconFileName = nil
            }
            try recipeService.exportRecipeJSON(finalized, to: destURL)
            statusMessage = "[SIDECAR] Saved \(destURL.lastPathComponent) next to \(exeURL.lastPathComponent)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func inspectRecipeFile(at url: URL) throws -> InspectedRecipePackage {
        try recipeService.inspectImportedFile(at: url)
    }

    public func importBundledRecipePackage(
        _ inspected: InspectedRecipePackage,
        launchAfterImport: Bool
    ) async {
        isBusy = true
        defer { isBusy = false }

        do {
            let recipe = inspected.recipe
            let preferredId = recipe.bottleTemplate.preferredEngineId
            let enginePair: (manifest: EngineManifest, rootURL: URL)
            if let preferredId, let matched = engines.first(where: { $0.id == preferredId }) {
                enginePair = (matched.manifest, matched.rootURL)
            } else {
                enginePair = try await engineRegistry.defaultEngine()
            }

            let created = try bottleService.createBottle(
                displayName: "\(recipe.title) Bottle",
                engine: enginePair.manifest,
                engineRootURL: enginePair.rootURL,
                windowsVersion: recipe.bottleTemplate.windowsVersion
            )

            _ = try await applyBottleTemplate(
                recipe.bottleTemplate,
                to: created.config,
                prefixURL: created.prefixURL,
                engine: enginePair.manifest,
                engineRoot: enginePair.rootURL
            )

            let folderName = NotOverRecipeService.sanitizedFolderName(from: recipe.title)
            let gameDestDir = created.prefixURL
                .appendingPathComponent("drive_c/Games", isDirectory: true)
                .appendingPathComponent(folderName, isDirectory: true)
            try recipeService.extractPayload(from: inspected.sourceURL, into: gameDestDir)

            let exeURL: URL
            if let rel = recipe.acquisition.relativeExecutablePath {
                let candidate = gameDestDir.appendingPathComponent(rel, isDirectory: false)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    exeURL = candidate
                } else {
                    exeURL = try findFallbackExecutable(in: gameDestDir, preferredName: rel)
                }
            } else {
                exeURL = try findFallbackExecutable(in: gameDestDir, preferredName: nil)
            }

            await addGame(
                title: recipe.title,
                executableURL: exeURL,
                existingBottleId: created.config.bottleId,
                steamAppId: recipe.acquisition.steamAppId,
                ladderRung: recipe.ladderRung,
                recipe: recipe,
                iconData: inspected.extractedIconData,
                launchAfterAdd: launchAfterImport
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func provisionBottleAndPrepareInstaller(
        for inspected: InspectedRecipePackage,
        externalInstallerURL: URL?
    ) async throws -> (bottle: BottleConfig, installerURL: URL, prefixURL: URL) {
        let recipe = inspected.recipe
        let preferredId = recipe.bottleTemplate.preferredEngineId
        let enginePair: (manifest: EngineManifest, rootURL: URL)
        if let preferredId, let matched = engines.first(where: { $0.id == preferredId }) {
            enginePair = (matched.manifest, matched.rootURL)
        } else {
            enginePair = try await engineRegistry.defaultEngine()
        }

        let created = try bottleService.createBottle(
            displayName: "\(recipe.title) Bottle",
            engine: enginePair.manifest,
            engineRootURL: enginePair.rootURL,
            windowsVersion: recipe.bottleTemplate.windowsVersion
        )

        let updatedBottle = try await applyBottleTemplate(
            recipe.bottleTemplate,
            to: created.config,
            prefixURL: created.prefixURL,
            engine: enginePair.manifest,
            engineRoot: enginePair.rootURL
        )

        let resolvedInstallerURL: URL
        if let externalInstallerURL {
            resolvedInstallerURL = externalInstallerURL
        } else if inspected.isArchive && inspected.hasBundledPayload {
            let installerStaging = created.prefixURL
                .appendingPathComponent("drive_c/windows/temp/notover-recipe-installer", isDirectory: true)
            try recipeService.extractPayload(from: inspected.sourceURL, into: installerStaging)
            resolvedInstallerURL = try findFallbackExecutable(
                in: installerStaging,
                preferredName: recipe.acquisition.installerFileName
            )
        } else {
            throw NotOverError.configurationInvalid(
                reason: "Please pick the installer .exe or .msi file for '\(recipe.title)'."
            )
        }

        return (updatedBottle, resolvedInstallerURL, created.prefixURL)
    }

    /// Provisions an isolated bottle and runs all installer steps defined in a `.notover` recipe in order
    /// (supporting both single installers and multi-setup base + DLC/patch sequences).
    public func runRecipeInstallerSteps(
        for inspected: InspectedRecipePackage,
        externalInstallerURLs: [URL] = []
    ) async throws -> InstallerRunOutcome {
        let recipe = inspected.recipe
        let preferredId = recipe.bottleTemplate.preferredEngineId
        let enginePair: (manifest: EngineManifest, rootURL: URL)
        if let preferredId, let matched = engines.first(where: { $0.id == preferredId }) {
            enginePair = (matched.manifest, matched.rootURL)
        } else {
            enginePair = try await engineRegistry.defaultEngine()
        }

        let created = try bottleService.createBottle(
            displayName: "\(recipe.title) Bottle",
            engine: enginePair.manifest,
            engineRootURL: enginePair.rootURL,
            windowsVersion: recipe.bottleTemplate.windowsVersion
        )

        let updatedBottle = try await applyBottleTemplate(
            recipe.bottleTemplate,
            to: created.config,
            prefixURL: created.prefixURL,
            engine: enginePair.manifest,
            engineRoot: enginePair.rootURL
        )

        var stagingToCleanup: URL?
        defer {
            if let stagingToCleanup {
                try? FileManager.default.removeItem(at: stagingToCleanup)
            }
        }

        let resolvedSteps: [(url: URL, step: RecipeInstallerStep)]
        let declaredSteps = recipe.acquisition.resolvedInstallerSteps

        if !externalInstallerURLs.isEmpty {
            let orderedExternal = GameInstallerService.orderInstallerSequence(
                externalInstallerURLs,
                preferredTitle: recipe.title
            )
            if !declaredSteps.isEmpty {
                var matched: [(url: URL, step: RecipeInstallerStep)] = []
                var remaining = orderedExternal
                for step in declaredSteps {
                    if let idx = remaining.firstIndex(where: {
                        $0.lastPathComponent.lowercased() == step.fileName.lowercased()
                    }) {
                        let url = remaining.remove(at: idx)
                        matched.append((url, step))
                    }
                }
                for leftover in remaining {
                    matched.append((leftover, RecipeInstallerStep(
                        fileName: leftover.lastPathComponent,
                        arguments: recipe.acquisition.installerArguments,
                        preferInnoextract: recipe.acquisition.preferInnoextract
                    )))
                }
                resolvedSteps = matched
            } else {
                resolvedSteps = orderedExternal.map {
                    ($0, RecipeInstallerStep(
                        fileName: $0.lastPathComponent,
                        arguments: recipe.acquisition.installerArguments,
                        preferInnoextract: recipe.acquisition.preferInnoextract
                    ))
                }
            }
        } else if inspected.isArchive && inspected.hasBundledPayload {
            let installerStaging = created.prefixURL
                .appendingPathComponent("drive_c/windows/temp/notover-recipe-installer", isDirectory: true)
            stagingToCleanup = installerStaging
            statusMessage = "[IMPORT] Extracting bundled installer payload..."
            try recipeService.extractPayload(from: inspected.sourceURL, into: installerStaging)

            if declaredSteps.isEmpty {
                let single = try findFallbackExecutable(
                    in: installerStaging,
                    preferredName: recipe.acquisition.installerFileName
                )
                resolvedSteps = [(single, RecipeInstallerStep(
                    fileName: single.lastPathComponent,
                    arguments: recipe.acquisition.installerArguments,
                    preferInnoextract: recipe.acquisition.preferInnoextract
                ))]
            } else {
                var paired: [(url: URL, step: RecipeInstallerStep)] = []
                for step in declaredSteps {
                    let url = try findFallbackExecutable(in: installerStaging, preferredName: step.fileName)
                    paired.append((url, step))
                }
                resolvedSteps = paired
            }
        } else {
            throw NotOverError.configurationInvalid(
                reason: "Please pick the installer .exe or .msi file(s) for '\(recipe.title)'."
            )
        }

        let innoextractAvailable = GameInstallerService.findInnoextractExecutable() != nil
        let allUseInnoextract = innoextractAvailable && !resolvedSteps.isEmpty && resolvedSteps.allSatisfy { pair in
            pair.step.preferInnoextract ?? recipe.acquisition.preferInnoextract ?? false
        }

        if allUseInnoextract {
            return try await extractInnoSetupInstallerSequence(
                installerURLs: resolvedSteps.map(\.url),
                target: .existingBottle(bottleId: updatedBottle.bottleId),
                installFolderName: NotOverRecipeService.sanitizedFolderName(from: recipe.title),
                preferredTitle: recipe.title
            )
        }

        return try await runGameInstallerSequence(
            installerURLs: resolvedSteps.map(\.url),
            perStepArguments: resolvedSteps.map { $0.step.arguments ?? recipe.acquisition.installerArguments ?? [] },
            target: .existingBottle(bottleId: updatedBottle.bottleId),
            preferredTitle: recipe.title
        )
    }

    private func applyBottleTemplate(
        _ template: RecipeBottleTemplate,
        to bottle: BottleConfig,
        prefixURL: URL,
        engine: EngineManifest,
        engineRoot: URL
    ) async throws -> BottleConfig {
        var updated = bottle
        updated.windowsVersion = template.windowsVersion
        updated.syncPrimitive = template.syncPrimitive
        updated.shaderVaultEnabled = template.shaderVaultEnabled
        updated.displayConfig = template.displayConfig
        if let qolTemplate = template.qolConfig {
            updated.qolConfig = qolTemplate
        }
        if let envOverrides = template.environmentOverrides {
            updated.environmentOverrides = envOverrides
        }
        try bottleService.saveBottle(updated)

        _ = try RegistrySynthesizer().writeRegistryPatchFile(for: updated, inside: prefixURL)
        let regPlan = RegistrySynthesizer().synthesizeApplyLaunchPlan(
            for: updated,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRoot,
            title: "Regedit Recipe Apply"
        )
        _ = try await supervisor.execute(plan: regPlan)

        let verbInstaller = DependencyVerbInstaller()
        for verbId in template.requiredVerbs where !updated.installedVerbs.contains(verbId) {
            if let spec = try? verbInstaller.verb(id: verbId) {
                let artifactURL = try await verbInstaller.ensureCachedArtifact(for: spec)
                let verbPlan = verbInstaller.synthesizeVerbLaunchPlan(
                    spec: spec,
                    artifactURL: artifactURL,
                    bottle: updated,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRoot
                )
                let verbSummary = try await supervisor.execute(plan: verbPlan)
                if verbSummary.exitCode == 0 {
                    updated.installedVerbs.append(verbId)
                    try bottleService.saveBottle(updated)
                }
            }
        }
        return updated
    }

    private func findFallbackExecutable(in directoryURL: URL, preferredName: String?) throws -> URL {
        let fm = FileManager.default
        let enumerator = fm.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        var candidates: [URL] = []
        while let item = enumerator?.nextObject() as? URL {
            let ext = item.pathExtension.lowercased()
            if ext == "exe" || ext == "msi" {
                candidates.append(item)
            }
        }
        if let preferredName {
            let target = URL(fileURLWithPath: preferredName).lastPathComponent.lowercased()
            if let matched = candidates.first(where: { $0.lastPathComponent.lowercased() == target }) {
                return matched
            }
        }
        let nonUtility = candidates.first {
            let n = $0.lastPathComponent.lowercased()
            return !n.contains("unins") && !n.contains("crash")
        }
        guard let picked = nonUtility ?? candidates.first else {
            throw NotOverError.configurationInvalid(
                reason: "No Windows executable found inside extracted .notover payload."
            )
        }
        return picked
    }

    public func fetchEngineCatalog(from urlString: String) {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = "Invalid engine catalog URL."
            return
        }
        isBusy = true
        let currentPaths = self.paths
        Task {
            defer { self.isBusy = false }
            do {
                let entries = try await EngineCatalogDownloader(paths: currentPaths).fetchCatalog(from: url)
                self.catalogEntries = entries
                self.statusMessage = "[CATALOG] Loaded \(entries.count) engine entries."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func installCatalogEngine(_ entry: EngineCatalogEntry) {
        isBusy = true
        let currentPaths = self.paths
        Task {
            defer { self.isBusy = false }
            do {
                let installed = try await EngineCatalogDownloader(paths: currentPaths).installEngine(entry: entry)
                await self.reloadAll()
                self.statusMessage = "[ENGINE] Installed '\(installed.manifest.engineId)'."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func switchBottleEngine(bottleId: UUID, toEngineId: String) {
        isBusy = true
        let currentPaths = self.paths
        Task {
            defer { self.isBusy = false }
            do {
                _ = try await EngineCatalogDownloader(paths: currentPaths)
                    .switchBottleEngine(bottleId: bottleId, toEngineId: toEngineId)
                await self.reloadAll()
                self.statusMessage = "[ENGINE] Switched bottle to '\(toEngineId)'."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func registerSteamCompatibilityTool() {
        do {
            let compatDir = try steamService.registerCompatibilityTool(
                notoverExecutableURL: resolveNotoverCLIURL()
            )
            statusMessage = "[STEAM-PLAY] Registered NotOver compatibility tool at \(compatDir.path)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func runSelfTestHarness() {
        guard !isBusy else { return }
        isBusy = true
        isConsoleExpanded = true
        consoleEntries.removeAll()
        errorMessage = nil
        statusMessage = "[SELFTEST] Running notover_test.exe verification harness..."

        let currentPaths = self.paths
        Task {
            defer { self.isBusy = false }
            let logBuffer = LogRingBuffer(capacity: 500)
            let forwardTask = Task { @MainActor in
                for await entry in await logBuffer.subscribe() {
                    self.appendConsoleEntry(entry)
                }
            }
            do {
                let report = try await SelfTestHarnessRunner().run(
                    paths: currentPaths,
                    timeoutSeconds: 30,
                    logBuffer: logBuffer
                )
                await logBuffer.finishAllStreams()
                _ = await forwardTask.value
                if report.passed {
                    self.statusMessage = "[SELFTEST PASS] \(report.engineId) · \(report.elapsedMs) ms"
                } else {
                    self.errorMessage = "Self-test failed (\(report.failureReason ?? "unknown"))."
                }
            } catch {
                await logBuffer.finishAllStreams()
                _ = await forwardTask.value
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func resolveNotoverCLIURL() -> URL {
        let fm = FileManager.default
        let bundledCli = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/notover")
        if fm.isExecutableFile(atPath: bundledCli.path) {
            return bundledCli
        }
        let siblingCli = URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent()
            .appendingPathComponent("notover")
        if fm.isExecutableFile(atPath: siblingCli.path) {
            return siblingCli
        }
        let applicationsCli = URL(fileURLWithPath: "/Applications/NotOver.app/Contents/MacOS/notover")
        if fm.isExecutableFile(atPath: applicationsCli.path) {
            return applicationsCli
        }
        return bundledCli
    }

    private func appendConsoleEntry(_ entry: LogEntry) {
        if consoleEntries.count >= 1000 {
            consoleEntries.removeFirst(consoleEntries.count - 999)
        }
        consoleEntries.append(entry)
    }
}
