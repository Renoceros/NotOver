import Foundation
import Observation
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

    public var games: [GameProfile] = []
    public var bottles: [BottleConfig] = []
    public var engines: [DiscoveredEngineItem] = []
    public var catalogEntries: [EngineCatalogEntry] = []
    public var steamApps: [InstalledSteamApp] = []

    public var selectedGameId: UUID?
    public var runningGameIds: Set<UUID> = []
    public var activeInstallerSessionId: UUID?
    public var liveTelemetry: [UUID: ProcessTelemetrySnapshot] = [:]
    public var consoleEntries: [LogEntry] = []
    public var isConsoleExpanded: Bool = true
    public var isBusy: Bool = false
    public var statusMessage: String?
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
            let discovered = try await engineRegistry.discoverEngines()
            self.engines = discovered.map { DiscoveredEngineItem(manifest: $0.manifest, rootURL: $0.rootURL) }
            self.bottles = try bottleService.listBottles()
            self.games = try await gameStore.listGames()
            self.steamApps = (try? steamService.discoverInstalledApps()) ?? []
            if selectedGameId == nil {
                selectedGameId = games.first?.gameId
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func inspectPreview(
        executableURL: URL,
        engineId: String? = nil
    ) throws -> (metadata: PEMetadata, suggestedRoute: GraphicsRoute?) {
        let meta = try peInspector.inspect(executableURL: executableURL, scanCompanionDirectory: true)
        let selectedEngine = engineId.flatMap { id in engines.first(where: { $0.id == id }) } ?? engines.first
        let route = selectedEngine.map { graphicsRouter.resolveRoute(for: meta, engine: $0.manifest) }
        return (meta, route)
    }

    public func addGame(
        title: String,
        executableURL: URL,
        engineId: String? = nil,
        existingBottleId: UUID? = nil,
        steamAppId: Int? = nil,
        ladderRung: Int = 1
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
                let driveCPrefix = stdPrefix.appendingPathComponent("drive_c", isDirectory: true).path
                if !cleanURL.path.hasPrefix(driveCPrefix + "/") {
                    let exeDir = cleanURL.deletingLastPathComponent()
                    try bottleService.configureGameDriveMapping(
                        prefixURL: stdPrefix,
                        driveLetter: "g:",
                        targetDirectoryURL: exeDir
                    )
                    var mappings = loadedBottle.driveMappings ?? [:]
                    mappings["g:"] = exeDir.path
                    loadedBottle.driveMappings = mappings
                    try bottleService.saveBottle(loadedBottle)
                }
                let (bottleEngine, _) = try await engineRegistry.engine(id: loadedBottle.engineId)
                resolvedBottleId = loadedBottle.bottleId
                resolvedEngineManifest = bottleEngine
            } else {
                let enginePair: (manifest: EngineManifest, rootURL: URL)
                if let engineId, let matched = engines.first(where: { $0.id == engineId }) {
                    enginePair = (matched.manifest, matched.rootURL)
                } else {
                    enginePair = try await engineRegistry.defaultEngine()
                }

                let createdBottle = try bottleService.createBottle(
                    displayName: "\(title) Bottle",
                    engine: enginePair.manifest,
                    engineRootURL: enginePair.rootURL,
                    gameDirectoryToMap: cleanURL.deletingLastPathComponent()
                )
                resolvedBottleId = createdBottle.config.bottleId
                resolvedEngineManifest = enginePair.manifest
            }

            let route = graphicsRouter.resolveRoute(for: metadata, engine: resolvedEngineManifest)
            let steamIntegration = (steamAppId != nil)
                ? SteamIntegration(mode: .appidFileOnly, steamAppId: steamAppId)
                : SteamIntegration(mode: .none)

            let profile = GameProfile(
                title: title,
                bottleId: resolvedBottleId,
                executablePath: cleanURL.path,
                workingDirectory: cleanURL.deletingLastPathComponent().path,
                ladderRung: ladderRung,
                peMetadata: metadata,
                graphicsRoute: route,
                steamIntegration: steamIntegration
            )

            try await gameStore.saveGame(profile)
            await reloadAll()
            selectedGameId = profile.gameId
            statusMessage = "[ADDED] '\(title)' provisioned via APFS CoW (\(route.backend.rawValue))."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func runGameInstaller(
        installerURL: URL,
        arguments: [String],
        target: InstallerBottleTarget,
        preferredTitle: String? = nil
    ) async throws -> InstallerRunOutcome {
        isBusy = true
        isConsoleExpanded = true
        consoleEntries.removeAll()
        errorMessage = nil
        defer {
            self.isBusy = false
            self.activeInstallerSessionId = nil
        }

        let installerService = GameInstallerService(paths: paths)
        var bottle: BottleConfig
        let prefixURL: URL
        let engine: EngineManifest
        let engineRootURL: URL

        switch target {
        case let .newBottle(name, engineId, windowsVersion):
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
            bottle = created.config
            prefixURL = created.prefixURL

        case let .existingBottle(bottleId):
            let loaded = try bottleService.loadBottle(id: bottleId)
            bottle = loaded.config
            prefixURL = loaded.prefixURL
            (engine, engineRootURL) = try await engineRegistry.engine(id: bottle.engineId)
        }

        let preSnapshot = installerService.snapshotDriveCExecutables(prefixURL: prefixURL)
        let prepared = try installerService.synthesizeInstallerLaunchPlan(
            installerURL: installerURL,
            additionalArguments: arguments,
            bottle: &bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRootURL,
            bottleService: bottleService
        )
        try bottleService.saveBottle(bottle)

        activeInstallerSessionId = prepared.plan.gameId
        statusMessage = "[INSTALLER] Running '\(installerURL.lastPathComponent)' inside '\(bottle.displayName)'..."

        let ts = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let logURL = paths.logsDirURL.appendingPathComponent("\(ts)-installer-\(bottle.bottleId.uuidString).log")
        let logBuffer = LogRingBuffer(capacity: 2000, logFileURL: logURL)
        let forwardTask = Task { @MainActor in
            for await entry in await logBuffer.subscribe() {
                self.appendConsoleEntry(entry)
            }
        }

        let summary: ProcessExitSummary
        do {
            summary = try await supervisor.execute(plan: prepared.plan, logBuffer: logBuffer)
        } catch {
            _ = await forwardTask.value
            if prepared.mappedTemporaryInstallerDrive {
                try? installerService.cleanupTemporaryInstallerDriveMapping(
                    bottle: &bottle,
                    prefixURL: prefixURL,
                    bottleService: bottleService
                )
            }
            errorMessage = error.localizedDescription
            throw error
        }
        _ = await forwardTask.value

        if prepared.mappedTemporaryInstallerDrive {
            try? installerService.cleanupTemporaryInstallerDriveMapping(
                bottle: &bottle,
                prefixURL: prefixURL,
                bottleService: bottleService
            )
        }

        let newCandidates = installerService.diffAndRankNewExecutables(
            before: preSnapshot,
            in: prefixURL,
            installerURL: installerURL,
            preferredTitle: preferredTitle
        )
        let allUserExecutables = installerService.discoverAllUserExecutables(
            in: prefixURL,
            installerURL: installerURL,
            preferredTitle: preferredTitle
        )

        await reloadAll()
        statusMessage = "[INSTALLER] Finished '\(installerURL.lastPathComponent)' (exit=\(summary.exitCode), \(newCandidates.count) new exe(s))."
        return InstallerRunOutcome(
            bottle: bottle,
            prefixURL: prefixURL,
            exitCode: summary.exitCode,
            cleanReap: summary.reaperCleanShutdown,
            isInnoSetup: installerService.isInnoSetupInstaller(installerURL: installerURL),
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
        let bottle: BottleConfig
        let prefixURL: URL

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
            bottle = created.config
            prefixURL = created.prefixURL

        case let .existingBottle(bottleId):
            let loaded = try bottleService.loadBottle(id: bottleId)
            bottle = loaded.config
            prefixURL = loaded.prefixURL
        }

        let preSnapshot = installerService.snapshotDriveCExecutables(prefixURL: prefixURL)
        let destDir = try installerService.defaultInstallTargetDirectory(
            prefixURL: prefixURL,
            title: installFolderName
        )

        statusMessage = "[INNOEXTRACT] Unpacking '\(installerURL.lastPathComponent)' into '\(destDir.lastPathComponent)'..."
        let ts = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let logURL = paths.logsDirURL.appendingPathComponent("\(ts)-innoextract-\(bottle.bottleId.uuidString).log")
        let logBuffer = LogRingBuffer(capacity: 2000, logFileURL: logURL)
        await logBuffer.append(source: .supervisor, line: "[INNOEXTRACT] \(innoextractURL.path) -g -m -d \"\(destDir.path)\" \"\(installerURL.path)\"")

        let forwardTask = Task { @MainActor in
            for await entry in await logBuffer.subscribe() {
                self.appendConsoleEntry(entry)
            }
        }

        let exitCode = try await installerService.runInnoextract(
            installerURL: installerURL,
            destinationDirectoryURL: destDir,
            innoextractURL: innoextractURL,
            onOutputLine: { line in
                Task {
                    await logBuffer.append(source: .stdout, line: line)
                }
            }
        )
        await logBuffer.append(source: .supervisor, line: "[INNOEXTRACT] Exited with code \(exitCode)")
        await logBuffer.finishAllStreams()
        _ = await forwardTask.value

        let newCandidates = installerService.diffAndRankNewExecutables(
            before: preSnapshot,
            in: prefixURL,
            installerURL: installerURL,
            preferredTitle: preferredTitle
        )
        let allUserExecutables = installerService.discoverAllUserExecutables(
            in: prefixURL,
            installerURL: installerURL,
            preferredTitle: preferredTitle
        )

        await reloadAll()
        statusMessage = "[INNOEXTRACT] Unpacked '\(installerURL.lastPathComponent)' (exit=\(exitCode), \(newCandidates.count) new exe(s))."
        return InstallerRunOutcome(
            bottle: bottle,
            prefixURL: prefixURL,
            exitCode: exitCode,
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
        guard let (_, _, prefixURL) = try? bottleService.loadBottle(id: bottleId) else {
            return nil
        }
        let candidates = GameInstallerService(paths: paths).discoverAllUserExecutables(
            in: prefixURL,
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

    public func deleteGame(_ game: GameProfile, alsoDeleteBottle: Bool) async {
        do {
            try await gameStore.deleteGame(id: game.gameId)
            if alsoDeleteBottle {
                try? bottleService.deleteBottle(id: game.bottleId)
            }
            if selectedGameId == game.gameId {
                selectedGameId = nil
            }
            await reloadAll()
            statusMessage = "[DELETED] Removed '\(game.title)'."
        } catch {
            errorMessage = error.localizedDescription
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
            engineRootURL: engineItem.rootURL
        )
    }

    public func launchGame(_ game: GameProfile) {
        guard !runningGameIds.contains(game.gameId) else { return }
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
                var (bottle, _, prefixURL) = try currentBottleService.loadBottle(id: game.bottleId)
                let exeURL = URL(fileURLWithPath: game.executablePath).standardizedFileURL
                if !exeURL.path.hasPrefix(prefixURL.path) {
                    let exeDir = exeURL.deletingLastPathComponent()
                    try currentBottleService.configureGameDriveMapping(
                        prefixURL: prefixURL,
                        driveLetter: "g:",
                        targetDirectoryURL: exeDir
                    )
                    var mappings = bottle.driveMappings ?? [:]
                    mappings["g:"] = exeDir.path
                    bottle.driveMappings = mappings
                }

                let (engine, engineRootURL) = try await currentEngineRegistry.engine(id: bottle.engineId)
                let plan = try EnvironmentSynthesizer(paths: currentPaths).synthesizeLaunchPlan(
                    game: game,
                    bottle: bottle,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRootURL
                )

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

                var refreshed = game
                refreshed.latestBenchmark = BenchmarkRecord(
                    recordedAtUtc: ISO8601DateFormatter().string(from: Date()),
                    coldLaunchMs: summary.wallClockDurationMs,
                    peakRssMb: summary.peakFootprintMb,
                    cleanShutdownVerified: summary.reaperCleanShutdown,
                    status: (summary.exitCode == 0 && summary.reaperCleanShutdown) ? .verifiedGold : .crashes
                )
                try? await currentGameStore.saveGame(refreshed)

                self.runningGameIds.remove(game.gameId)
                self.liveTelemetry.removeValue(forKey: game.gameId)
                await self.reloadAll()
                self.statusMessage = "[EXITED] '\(game.title)' code=\(summary.exitCode) peak=\(String(format: "%.1f", summary.peakFootprintMb))MB cleanReap=\(summary.reaperCleanShutdown)"
            } catch {
                self.runningGameIds.remove(game.gameId)
                self.liveTelemetry.removeValue(forKey: game.gameId)
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func stopGame(_ game: GameProfile) {
        Task {
            await supervisor.stop(gameId: game.gameId)
        }
    }

    public func installSteamWindowsDepot(appId: Int, title: String, ladderRung: Int) {
        isBusy = true
        isConsoleExpanded = true
        consoleEntries.removeAll()
        errorMessage = nil
        statusMessage = "[STEAM] Starting DepotDownloader QR session for AppID \(appId)..."

        let destDir = paths.rootURL
            .appendingPathComponent("Games", isDirectory: true)
            .appendingPathComponent("steam-\(appId)", isDirectory: true)

        Task {
            defer { self.isBusy = false }
            let logBuffer = LogRingBuffer(capacity: 2000)
            let forwardTask = Task { @MainActor in
                for await entry in await logBuffer.subscribe() {
                    self.appendConsoleEntry(entry)
                }
            }

            do {
                let installer = SteamDepotInstaller()
                let exes = try await installer.downloadWindowsDepot(
                    appId: appId,
                    destinationDirectoryURL: destDir,
                    authMode: .qrCode,
                    logBuffer: logBuffer
                )
                _ = await forwardTask.value

                let filtered = exes.filter {
                    let n = $0.lastPathComponent.lowercased()
                    return !n.contains("unins") && !n.contains("crash") && !n.contains("vc_redist")
                }
                guard let chosenExe = filtered.first ?? exes.first else {
                    self.errorMessage = "Depot downloaded to \(destDir.path), but no .exe binary was found."
                    return
                }

                await self.addGame(
                    title: title.isEmpty ? chosenExe.deletingPathExtension().lastPathComponent : title,
                    executableURL: chosenExe,
                    engineId: nil,
                    steamAppId: appId,
                    ladderRung: ladderRung
                )
            } catch {
                await logBuffer.finishAllStreams()
                _ = await forwardTask.value
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func saveAndApplyBottleConfig(_ updated: BottleConfig) {
        isBusy = true
        let currentBottleService = self.bottleService
        let currentRegistry = self.engineRegistry
        let currentSupervisor = self.supervisor
        Task {
            defer { self.isBusy = false }
            do {
                try currentBottleService.saveBottle(updated)
                let (_, _, prefixURL) = try currentBottleService.loadBottle(id: updated.bottleId)
                _ = try RegistrySynthesizer().writeRegistryPatchFile(for: updated, inside: prefixURL)
                let (engine, engineRoot) = try await currentRegistry.engine(id: updated.engineId)
                let resolved = engine.resolvedPaths(rootDirectory: engineRoot)
                let wineLibURL = resolved.rootURL.appendingPathComponent("wine/lib").standardizedFileURL
                let plan = LaunchPlan(
                    gameId: UUID(),
                    title: "Regedit Apply",
                    bottleId: updated.bottleId,
                    engineId: engine.engineId,
                    translationProfile: engine.translationProfile,
                    prefixURL: prefixURL,
                    wineExecutableURL: resolved.wineBinaryURL,
                    wineserverExecutableURL: resolved.wineserverBinaryURL,
                    targetExecutableURL: resolved.wineBinaryURL,
                    windowsExecutablePath: nil,
                    workingDirectoryURL: prefixURL,
                    arguments: ["regedit", "/S", "C:\\windows\\temp\\notover-display.reg"],
                    environment: [
                        "WINEPREFIX": prefixURL.path,
                        "WINELOADER": resolved.wineBinaryURL.path,
                        "WINESERVER": resolved.wineserverBinaryURL.path,
                        "WINEDEBUG": "-all",
                        "DYLD_FALLBACK_LIBRARY_PATH": [resolved.unixLibDirURL.path, wineLibURL.path, "/usr/lib"].joined(separator: ":")
                    ],
                    graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
                )
                _ = try await currentSupervisor.execute(plan: plan)
                await self.reloadAll()
                self.statusMessage = "[SAVED] Bottle display & registry applied (DPI \(updated.displayConfig.dpi))."
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func installVerb(_ verbId: String, into bottleId: UUID) {
        isBusy = true
        let currentBottleService = self.bottleService
        let currentRegistry = self.engineRegistry
        let currentSupervisor = self.supervisor
        Task {
            defer { self.isBusy = false }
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
        do {
            let cliURL = resolveNotoverCLIURL()
            let exportedURL = try AppTrampolineExporter().exportTrampoline(for: game, notoverCLIURL: cliURL)
            statusMessage = "[EXPORTED] \(exportedURL.path)"
        } catch {
            errorMessage = error.localizedDescription
        }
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

    private func resolveNotoverCLIURL() -> URL {
        let bundledCli = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/notover")
        if FileManager.default.isExecutableFile(atPath: bundledCli.path) {
            return bundledCli
        }
        return URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent()
            .appendingPathComponent("notover")
    }

    private func appendConsoleEntry(_ entry: LogEntry) {
        if consoleEntries.count >= 1000 {
            consoleEntries.removeFirst(consoleEntries.count - 999)
        }
        consoleEntries.append(entry)
    }
}
