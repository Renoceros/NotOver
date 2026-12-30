import CoreGraphics
import Darwin
import Foundation
import NotOverBridges
import NotOverCore
import NotOverModels
import NotOverPE
import NotOverRuntime

@main
struct NotOverCLIEntry {
    static func main() async {
        do {
            try await runCLI(arguments: Array(CommandLine.arguments.dropFirst()))
        } catch {
            fputs("[ERROR] \(error.localizedDescription)\n", stderr)
            Foundation.exit(1)
        }
    }

    private static func runCLI(arguments: [String]) async throws {
        guard let subcommand = arguments.first else {
            printUsage()
            return
        }
        let rest = Array(arguments.dropFirst())
        let paths = AppPaths()
        try paths.ensureDirectoriesExist()

        switch subcommand {
        case "help", "--help", "-h":
            printUsage()
        case "doctor":
            try await runDoctor(args: rest, paths: paths)
        case "inspect":
            try await runInspect(args: rest, paths: paths)
        case "engine":
            try await runEngine(args: rest, paths: paths)
        case "bottle":
            try await runBottle(args: rest, paths: paths)
        case "verb":
            try await runVerb(args: rest, paths: paths)
        case "vault":
            try runVault(args: rest, paths: paths)
        case "game":
            try await runGame(args: rest, paths: paths)
        case "install":
            try await runInstaller(args: rest, paths: paths)
        case "run":
            try await runLaunch(args: rest, paths: paths)
        case "export-app":
            try await runExportApp(args: rest, paths: paths)
        case "export-recipe":
            try await runExportRecipe(args: rest, paths: paths)
        case "steam":
            try await runSteam(args: rest, paths: paths)
        default:
            throw NotOverError.configurationInvalid(reason: "Unknown command '\(subcommand)'. Run 'notover help'.")
        }
    }

    // MARK: - Usage

    private static func currentPointerDisplayId() -> UInt32? {
        guard let event = CGEvent(source: nil) else {
            return nil
        }
        let point = event.location
        var displayId: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &displayId, &count) == .success,
              count > 0,
              displayId != 0 else {
            return nil
        }
        return displayId
    }

    private static func printUsage() {
        let text = """
        NotOver — Zero-VM 100% Open-Source macOS Windows Game Orchestrator

        USAGE:
          notover doctor [--fix-signatures] [--entitlements <plist>] [--self-test] [--engine <id>]
          notover inspect <path-to-exe> [--json]
          notover engine list
          notover bottle list
          notover bottle create <name> [--engine <engine-id>] [--win win10|win11|win7]
          notover bottle config <bottle-uuid> [--retina true|false] [--dpi <96..384>] [--win win10|win11|win7] [--sync msync|esync|server] [--apply]
          notover bottle delete <bottle-uuid>
          notover verb list
          notover verb install <verb-id> --bottle <bottle-uuid>
          notover vault status | purge
          notover game list
          notover game add --title <title> --exe <path> [--bottle <uuid>] [--steam-appid <id>] [--rung <0..5>]
          notover game delete <game-uuid>
          notover install <path-to-installer> [--bottle <uuid> | --name <bottle-name> --engine <id> --win win10|win11|win7] [--title <title>] [--rung <0..5>] [--steam-appid <id>] [--innoextract] [--auto-add] [--trace] [-- <installer-args>...]
          notover run <game-uuid-or-title> [--metal-hud] [--backend <id>] [--icd <id>] [--trace] [--timeout <sec>] [--record-benchmark] [-- <exe-args>...]
          notover export-app <game-uuid-or-title> [--out <dir>]
          notover export-recipe <game-uuid-or-title> --out <file.notover> [--include-installer] [--installer <path>] [--icon <png>] [--child-hints <a,b>] [--notes <text>]
          notover steam list
          notover steam install <appid> [--qr | --user <username>] [--title <title>] [--rung <0..5>]
          notover steam register-compat-tool
        """
        print(text)
    }

    // MARK: - Doctor

    private static func runDoctor(args: [String], paths: AppPaths) async throws {
        let fixSignatures = args.contains("--fix-signatures")
        let runSelfTest = args.contains("--self-test")
        let engineOverride = flagValue("--engine", in: args)
        let customPlist = flagValue("--entitlements", in: args).map { URL(fileURLWithPath: $0) }

        print("========================================================================")
        print("  NotOver System & Runtime Doctor")
        print("========================================================================")

        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let pageSize = getpagesize()
        #if arch(arm64)
        let hostArch = "arm64"
        #else
        let hostArch = "non-arm64"
        #endif
        print("[HOST] macOS \(osVer) | arch=\(hostArch) | pageSize=\(pageSize) bytes")
        print("[PATHS] Root: \(paths.rootURL.path)")

        let registry = EngineRegistryActor(paths: paths)
        let engines = try await registry.discoverEngines()
        if engines.isEmpty {
            print("[WARN] No FOSS Engine Bundles installed in \(paths.enginesDirURL.path)")
        } else {
            let verifier = CodesignVerifier()
            for (manifest, rootURL) in engines {
                let resolved = manifest.resolvedPaths(rootDirectory: rootURL)
                print("[ENGINE] \(manifest.engineId) (\(manifest.translationProfile.rawValue))")
                print("  Wine: \(manifest.components.wine.version) [\(manifest.components.wine.spdxLicense.rawValue)]")
                print("  CPU Translator: \(manifest.components.cpuTranslator.name) \(manifest.components.cpuTranslator.version)")
                print("  Vulkan ICD: \(manifest.components.vulkanDriver.name) \(manifest.components.vulkanDriver.version)")

                if FileManager.default.fileExists(atPath: resolved.wineBinaryURL.path) {
                    if fixSignatures, let plistURL = resolveEntitlementsPlist(explicit: customPlist) {
                        try verifier.repairAdHocSignature(at: resolved.wineBinaryURL, entitlementsPlistURL: plistURL)
                    }
                    let inspection = try verifier.inspectBinary(at: resolved.wineBinaryURL)
                    let missing = manifest.requiredEntitlements.filter { !inspection.grantedEntitlements.contains($0.rawValue) }
                    if inspection.isSigned && missing.isEmpty && !inspection.hasQuarantineAttribute {
                        print("  [PASS] Codesign & JIT entitlements verified on \(resolved.wineBinaryURL.lastPathComponent)")
                    } else {
                        print("  [WARN] Signature check: signed=\(inspection.isSigned) quarantine=\(inspection.hasQuarantineAttribute) missing=\(missing.map(\.rawValue))")
                    }
                } else {
                    print("  [FAIL] Missing wine binary at \(resolved.wineBinaryURL.path)")
                }

                let zLink = resolved.goldenTemplatePrefixDirURL.appendingPathComponent("dosdevices/z:")
                let hasZ = (try? FileManager.default.attributesOfItem(atPath: zLink.path)) != nil
                print("  [TEMPLATE] exists=\(FileManager.default.fileExists(atPath: resolved.goldenTemplatePrefixDirURL.path)) z_quarantined=\(!hasZ)")
            }
        }

        let steam = SteamIntegrationService()
        let steamApps = (try? steam.discoverInstalledApps()) ?? []
        print("[STEAM] Discovered \(steamApps.count) installed local Steam manifest(s).")
        let depotTool = SteamDepotInstaller()
        print("[DEPOT] Open-source DepotDownloader ready: \(depotTool.isToolInstalled())")

        let runner = SelfTestHarnessRunner()
        let hasHarness = runner.resolveTestExecutableURL(paths: paths) != nil
        print("[PROBES] Verification harness (notover_test.exe) ready: \(hasHarness)")

        if runSelfTest {
            print("[SELFTEST] Running notover_test.exe verification harness...")
            let logBuffer = LogRingBuffer(capacity: 500)
            let report = try await runner.run(
                paths: paths,
                engineOverrideId: engineOverride,
                timeoutSeconds: 30,
                logBuffer: logBuffer
            )
            if let marker = report.markerLine {
                print("  \(marker)")
            }
            if report.passed {
                print("  [PASS] Self-test passed via \(report.engineId) in \(report.elapsedMs) ms (cleanReap=\(report.cleanReap)).")
            } else {
                throw NotOverError.configurationInvalid(
                    reason: "Self-test harness failed (\(report.failureReason ?? "unknown"))."
                )
            }
        }
    }

    // MARK: - Inspect

    private static func runInspect(args: [String], paths: AppPaths) async throws {
        let positional = args.filter { !$0.hasPrefix("--") }
        guard let exePath = positional.first else {
            throw NotOverError.configurationInvalid(reason: "Usage: notover inspect <path-to-exe> [--json]")
        }
        let emitJson = args.contains("--json")
        let url = URL(fileURLWithPath: exePath).standardizedFileURL

        let inspector = PEBinaryInspector()
        let metadata = try inspector.inspect(executableURL: url, scanCompanionDirectory: true)

        if emitJson {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(metadata)
            print(String(decoding: data, as: UTF8.self))
            return
        }

        print("[PE INSPECT] \(url.path)")
        print("  Machine:            \(metadata.machine.rawValue) (64-bit: \(metadata.is64Bit))")
        print("  Subsystem:          \(metadata.subsystem.rawValue)")
        print("  Section Alignment:  \(metadata.sectionAlignmentBytes) bytes")
        print("  Graphics APIs:      \(metadata.importedGraphicsApis.map(\.rawValue).joined(separator: ", "))")
        print("  Runtime Tags:       \(metadata.detectedRuntimeTags.map(\.rawValue).joined(separator: ", "))")

        let registry = EngineRegistryActor(paths: paths)
        if let (engine, _) = try? await registry.defaultEngine() {
            let route = GraphicsRouter().resolveRoute(for: metadata, engine: engine)
            print("  Auto Graphics Route: \(route.backend.rawValue) (ICD: \(route.vulkanIcd.rawValue)) via \(engine.engineId)")
        }
    }

    // MARK: - Engine

    private static func runEngine(args: [String], paths: AppPaths) async throws {
        guard args.first == "list" || args.isEmpty else {
            throw NotOverError.configurationInvalid(reason: "Usage: notover engine list")
        }
        let registry = EngineRegistryActor(paths: paths)
        let engines = try await registry.discoverEngines()
        if engines.isEmpty {
            print("[EMPTY] No engines installed under \(paths.enginesDirURL.path)")
            return
        }
        for (manifest, rootURL) in engines {
            print("\(manifest.engineId) | profile=\(manifest.translationProfile.rawValue) | version=\(manifest.version) | path=\(rootURL.path)")
        }
    }

    // MARK: - Bottle

    private static func runBottle(args: [String], paths: AppPaths) async throws {
        let sub = args.first ?? "list"
        let service = BottleCloneService(paths: paths)

        switch sub {
        case "list":
            let bottles = try service.listBottles()
            if bottles.isEmpty {
                print("[EMPTY] No bottles provisioned.")
                return
            }
            for b in bottles {
                print("\(b.bottleId.uuidString) | \(b.displayName) | engine=\(b.engineId) | win=\(b.windowsVersion.rawValue) | sync=\(b.syncPrimitive.rawValue)")
            }

        case "create":
            let rest = Array(args.dropFirst())
            guard let name = rest.first(where: { !$0.hasPrefix("--") }) else {
                throw NotOverError.configurationInvalid(reason: "Usage: notover bottle create <name> [--engine <id>] [--win win10|win11|win7]")
            }
            let engineIdOpt = flagValue("--engine", in: rest)
            let winRaw = flagValue("--win", in: rest) ?? "win10"
            guard let winVer = WindowsVersion(rawValue: winRaw) else {
                throw NotOverError.configurationInvalid(reason: "Invalid Windows version '\(winRaw)'")
            }

            let registry = EngineRegistryActor(paths: paths)
            let (engine, engineRoot) = try await (engineIdOpt != nil
                ? registry.engine(id: engineIdOpt!)
                : registry.defaultEngine())

            let started = ContinuousClock.now
            let created = try service.createBottle(
                displayName: name,
                engine: engine,
                engineRootURL: engineRoot,
                windowsVersion: winVer
            )
            let elapsedMs = started.duration(to: ContinuousClock.now).components.attoseconds / 1_000_000_000_000_000
            print("[CREATED] Bottle '\(created.config.displayName)' (\(created.config.bottleId.uuidString)) in \(elapsedMs)ms via APFS CoW")

        case "delete":
            guard args.count >= 2, let id = UUID(uuidString: args[1]) else {
                throw NotOverError.configurationInvalid(reason: "Usage: notover bottle delete <bottle-uuid>")
            }
            try service.deleteBottle(id: id)
            print("[DELETED] Bottle \(id.uuidString)")

        case "config":
            guard args.count >= 2, let id = UUID(uuidString: args[1]) else {
                throw NotOverError.configurationInvalid(reason: "Usage: notover bottle config <bottle-uuid> [--retina true|false] [--dpi <96..384>] [--win win10|win11|win7] [--sync msync|esync|server] [--apply]")
            }
            let rest = Array(args.dropFirst(2))
            var (config, _, prefixURL) = try service.loadBottle(id: id)

            if let retinaRaw = flagValue("--retina", in: rest) {
                config.displayConfig.retinaMode = (retinaRaw.lowercased() == "true" || retinaRaw == "1")
            }
            if let dpiRaw = flagValue("--dpi", in: rest), let dpi = Int(dpiRaw) {
                config.displayConfig.dpi = max(96, min(384, dpi))
            }
            if let winRaw = flagValue("--win", in: rest), let winVer = WindowsVersion(rawValue: winRaw) {
                config.windowsVersion = winVer
            }
            if let syncRaw = flagValue("--sync", in: rest), let sync = SyncPrimitive(rawValue: syncRaw) {
                config.syncPrimitive = sync
            }

            try service.saveBottle(config)
            let regURL = try RegistrySynthesizer().writeRegistryPatchFile(for: config, inside: prefixURL)
            print("[UPDATED] Bottle \(id.uuidString) | retina=\(config.displayConfig.retinaMode) dpi=\(config.displayConfig.dpi) win=\(config.windowsVersion.rawValue) sync=\(config.syncPrimitive.rawValue)")
            print("[REG] Synthesized \(regURL.path)")

            if rest.contains("--apply") {
                let registry = EngineRegistryActor(paths: paths)
                let (engine, engineRoot) = try await registry.engine(id: config.engineId)
                let plan = RegistrySynthesizer().synthesizeApplyLaunchPlan(
                    for: config,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRoot
                )
                let summary = try await WineProcessSupervisor().execute(plan: plan)
                print("[APPLIED] regedit exit=\(summary.exitCode) cleanReap=\(summary.reaperCleanShutdown)")
            }

        default:
            throw NotOverError.configurationInvalid(reason: "Unknown bottle command '\(sub)'")
        }
    }

    // MARK: - Verb

    private static func runVerb(args: [String], paths: AppPaths) async throws {
        let sub = args.first ?? "list"
        let installer = DependencyVerbInstaller()

        switch sub {
        case "list":
            for spec in DependencyVerbInstaller.builtinCatalog {
                print("\(spec.id) | \(spec.category) | \(spec.displayName)")
            }

        case "install":
            let rest = Array(args.dropFirst())
            guard let verbId = rest.first(where: { !$0.hasPrefix("--") }),
                  let bottleStr = flagValue("--bottle", in: rest),
                  let bottleId = UUID(uuidString: bottleStr) else {
                throw NotOverError.configurationInvalid(reason: "Usage: notover verb install <verb-id> --bottle <bottle-uuid>")
            }

            let spec = try installer.verb(id: verbId)
            let bottleService = BottleCloneService(paths: paths)
            var (bottle, _, prefixURL) = try bottleService.loadBottle(id: bottleId)
            let (engine, engineRoot) = try await EngineRegistryActor(paths: paths).engine(id: bottle.engineId)

            print("[VERB] Ensuring cached artifact for '\(spec.id)'...")
            let artifactURL = try await installer.ensureCachedArtifact(for: spec)
            let plan = installer.synthesizeVerbLaunchPlan(
                spec: spec,
                artifactURL: artifactURL,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRoot
            )

            let summary = try await WineProcessSupervisor().execute(plan: plan)
            guard summary.exitCode == 0 else {
                throw NotOverError.configurationInvalid(reason: "Verb '\(spec.id)' installer exited with code \(summary.exitCode)")
            }
            if !bottle.installedVerbs.contains(spec.id) {
                bottle.installedVerbs.append(spec.id)
                try bottleService.saveBottle(bottle)
            }
            print("[INSTALLED] Verb '\(spec.id)' applied to bottle \(bottleId.uuidString) in \(summary.wallClockDurationMs)ms")

        default:
            throw NotOverError.configurationInvalid(reason: "Unknown verb command '\(sub)'")
        }
    }

    // MARK: - Vault

    private static func runVault(args: [String], paths: AppPaths) throws {
        let sub = args.first ?? "status"
        let manager = ShaderVaultManager(paths: paths)
        switch sub {
        case "status":
            let bytes = manager.totalSizeBytes()
            let mb = Double(bytes) / 1_048_576.0
            print(String(format: "[VAULT] %@ | size=%.2f MB (%lld bytes)", paths.shaderVaultDirURL.path, mb, bytes))
        case "purge":
            try manager.purgeAll()
            print("[PURGED] Cleared global ShaderVault at \(paths.shaderVaultDirURL.path)")
        default:
            throw NotOverError.configurationInvalid(reason: "Unknown vault command '\(sub)'")
        }
    }

    // MARK: - Export App

    private static func runExportApp(args: [String], paths: AppPaths) async throws {
        guard let query = args.first(where: { !$0.hasPrefix("--") }) else {
            throw NotOverError.configurationInvalid(reason: "Usage: notover export-app <game-uuid-or-title> [--out <dir>]")
        }
        let store = GameCatalogStore(paths: paths)
        let games = try await store.listGames()
        let matched: GameProfile
        if let uuid = UUID(uuidString: query), let exact = games.first(where: { $0.gameId == uuid }) {
            matched = exact
        } else if let byTitle = games.first(where: { $0.title.localizedCaseInsensitiveContains(query) }) {
            matched = byTitle
        } else {
            throw NotOverError.configurationInvalid(reason: "No registered game matching '\(query)'")
        }

        let selfExe = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let destDir = flagValue("--out", in: args).map { URL(fileURLWithPath: $0).standardizedFileURL }
            ?? AppTrampolineExporter.defaultExportDirectoryURL()
        let fallbackIcon = selfExe
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/AppIcon.icns")

        let exportedURL = try AppTrampolineExporter().exportTrampoline(
            for: matched,
            notoverCLIURL: selfExe,
            destinationDirectoryURL: destDir,
            fallbackIconICNSURL: FileManager.default.fileExists(atPath: fallbackIcon.path) ? fallbackIcon : nil
        )
        print("[EXPORTED] \(exportedURL.path)")
    }

    // MARK: - Export Recipe (.notover)

    private static func runExportRecipe(args: [String], paths: AppPaths) async throws {
        guard let query = args.first(where: { !$0.hasPrefix("--") }),
              let outPath = flagValue("--out", in: args),
              !outPath.isEmpty else {
            throw NotOverError.configurationInvalid(
                reason: "Usage: notover export-recipe <game-uuid-or-title> --out <file.notover> [--include-installer] [--installer <path>] [--icon <png>] [--child-hints <a,b>] [--notes <text>]"
            )
        }

        let games = try await GameCatalogStore(paths: paths).listGames()
        let matched: GameProfile
        if let uuid = UUID(uuidString: query), let exact = games.first(where: { $0.gameId == uuid }) {
            matched = exact
        } else if let byTitle = games.first(where: { $0.title.localizedCaseInsensitiveContains(query) }) {
            matched = byTitle
        } else {
            throw NotOverError.configurationInvalid(reason: "No registered game matching '\(query)'")
        }

        let bottle = try BottleCloneService(paths: paths).loadBottle(id: matched.bottleId).config
        let recipeService = NotOverRecipeService(paths: paths)
        let includeInstaller = args.contains("--include-installer")
        let childHints = flagValue("--child-hints", in: args)?
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let notes = flagValue("--notes", in: args)

        var payloadURLs: [URL] = []
        var installerFileName: String?
        var installerArgs: [String]?
        var preferInnoextract: Bool? = args.contains("--prefer-innoextract") ? true : nil
        var installerSteps: [RecipeInstallerStep]?
        var kind: RecipeAcquisitionKind = .externalExecutable

        var explicitInstallerPaths: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "--installer", i + 1 < args.count {
                explicitInstallerPaths.append(args[i + 1])
                i += 2
            } else {
                i += 1
            }
        }
        let customTitle = flagValue("--title", in: args)

        if !explicitInstallerPaths.isEmpty {
            var urls: [URL] = []
            for p in explicitInstallerPaths {
                let url = URL(fileURLWithPath: p).standardizedFileURL
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw NotOverError.fileNotFound(path: url.path)
                }
                urls.append(url)
            }
            if urls.count == 1 && args.contains("--auto-sequence") {
                urls = GameInstallerService.discoverSiblingInstallers(for: urls[0])
            } else {
                urls = GameInstallerService.orderInstallerSequence(urls, preferredTitle: customTitle ?? matched.title)
            }

            let installerService = GameInstallerService(paths: paths)
            if preferInnoextract == nil && urls.allSatisfy({ installerService.isInnoSetupInstaller(installerURL: $0) }) {
                preferInnoextract = true
            }
            kind = .installerRequired
            installerFileName = urls.first?.lastPathComponent
            installerSteps = urls.map {
                RecipeInstallerStep(
                    fileName: $0.lastPathComponent,
                    arguments: nil,
                    preferInnoextract: preferInnoextract
                )
            }
            if includeInstaller {
                payloadURLs = NotOverRecipeService.installerCompanionFiles(forMany: urls)
            }
        } else if includeInstaller,
                  let discovered = recipeService.discoverInstallerSource(for: bottle, gameTitle: matched.title) {
            let seedUrl = URL(fileURLWithPath: discovered.installerPath).standardizedFileURL
            let urls = args.contains("--auto-sequence")
                ? GameInstallerService.discoverSiblingInstallers(for: seedUrl)
                : [seedUrl]
            kind = .installerRequired
            installerFileName = urls.first?.lastPathComponent ?? discovered.installerFileName
            installerArgs = (discovered.installerArguments?.isEmpty == false) ? discovered.installerArguments : nil
            preferInnoextract = preferInnoextract ?? discovered.usedInnoextract
            installerSteps = urls.map {
                RecipeInstallerStep(
                    fileName: $0.lastPathComponent,
                    arguments: installerArgs,
                    preferInnoextract: preferInnoextract
                )
            }
            payloadURLs = NotOverRecipeService.installerCompanionFiles(forMany: urls)
        } else if let appId = matched.steamIntegration.steamAppId, appId > 0 {
            kind = .steamDepot
        }

        var iconData: Data?
        if let iconPath = flagValue("--icon", in: args) {
            iconData = try Data(contentsOf: URL(fileURLWithPath: iconPath))
        } else {
            let siblingIcon = URL(fileURLWithPath: matched.executablePath)
                .deletingLastPathComponent()
                .appendingPathComponent(NotOverRecipeService.iconFileName, isDirectory: false)
            iconData = try? Data(contentsOf: siblingIcon)
        }

        var recipe = recipeService.synthesizeRecipe(
            from: matched,
            bottle: bottle,
            acquisitionKind: kind,
            installerFileName: installerFileName,
            installerArguments: installerArgs,
            preferInnoextract: preferInnoextract,
            installerSteps: installerSteps,
            supervisedChildProcessHints: childHints,
            notes: notes,
            includeIcon: iconData != nil
        )
        if let customTitle, !customTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recipe.title = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let outURL = URL(fileURLWithPath: outPath).standardizedFileURL
        try recipeService.exportNotOverArchive(
            recipe: recipe,
            iconPNGData: iconData,
            payloadSourceURLs: payloadURLs,
            to: outURL
        )
        print("[EXPORTED] \(outURL.path)")
    }

    // MARK: - Game

    private static func runGame(args: [String], paths: AppPaths) async throws {
        let sub = args.first ?? "list"
        let store = GameCatalogStore(paths: paths)

        switch sub {
        case "list":
            let games = try await store.listGames()
            if games.isEmpty {
                print("[EMPTY] No game profiles registered.")
                return
            }
            for g in games {
                let verdict = g.latestBenchmark?.status?.rawValue ?? "untested"
                print("\(g.gameId.uuidString) | [Rung \(g.ladderRung)] \(g.title) | arch=\(g.peMetadata.machine.rawValue) | route=\(g.graphicsRoute.backend.rawValue) | status=\(verdict)")
            }

        case "add":
            let rest = Array(args.dropFirst())
            guard let exeRaw = flagValue("--exe", in: rest) else {
                throw NotOverError.configurationInvalid(reason: "Missing --exe <path>")
            }
            let exeURL = URL(fileURLWithPath: exeRaw).standardizedFileURL
            let title = flagValue("--title", in: rest) ?? exeURL.deletingPathExtension().lastPathComponent
            let rung = flagValue("--rung", in: rest).flatMap(Int.init) ?? 1
            let steamAppId = flagValue("--steam-appid", in: rest).flatMap(Int.init)
            let bottleIdOpt = flagValue("--bottle", in: rest).flatMap(UUID.init(uuidString:))

            let metadata = try PEBinaryInspector().inspect(executableURL: exeURL, scanCompanionDirectory: true)
            let registry = EngineRegistryActor(paths: paths)
            let (engine, engineRoot) = try await registry.defaultEngine()
            let bottleService = BottleCloneService(paths: paths)

            let bottleConfig: BottleConfig
            if let explicitBottleId = bottleIdOpt {
                var loaded = try bottleService.loadBottle(id: explicitBottleId)
                if try bottleService.ensureExecutableDirectoryMappedIfNeeded(
                    for: exeURL,
                    bottle: &loaded.config,
                    prefixURL: loaded.prefixURL
                ) {
                    try bottleService.saveBottle(loaded.config)
                }
                bottleConfig = loaded.config
            } else {
                let created = try bottleService.createBottle(
                    displayName: "\(title) Bottle",
                    engine: engine,
                    engineRootURL: engineRoot,
                    gameDirectoryToMap: BottleCloneService.inferGameRootDirectory(for: exeURL)
                )
                bottleConfig = created.config
            }

            let route = GraphicsRouter().resolveRoute(for: metadata, engine: engine)
            let steamSpec: SteamIntegration
            if let steamAppId {
                steamSpec = SteamIntegration(mode: .appidFileOnly, steamAppId: steamAppId)
            } else {
                steamSpec = SteamIntegration(mode: .none)
            }

            let profile = GameProfile(
                title: title,
                bottleId: bottleConfig.bottleId,
                executablePath: exeURL.path,
                workingDirectory: exeURL.deletingLastPathComponent().path,
                ladderRung: rung,
                peMetadata: metadata,
                graphicsRoute: route,
                steamIntegration: steamSpec
            )
            try await store.saveGame(profile)
            print("[ADDED] '\(profile.title)' id=\(profile.gameId.uuidString) bottle=\(bottleConfig.bottleId.uuidString) route=\(route.backend.rawValue)")

        case "delete":
            guard args.count >= 2, let id = UUID(uuidString: args[1]) else {
                throw NotOverError.configurationInvalid(reason: "Usage: notover game delete <game-uuid>")
            }
            try await store.deleteGame(id: id)
            print("[DELETED] Game \(id.uuidString)")

        default:
            throw NotOverError.configurationInvalid(reason: "Unknown game command '\(sub)'")
        }
    }

    // MARK: - Installer

    private static func runInstaller(args: [String], paths: AppPaths) async throws {
        var cliArgs = args
        var passThroughArgs: [String] = []
        if let dashDashIdx = args.firstIndex(of: "--") {
            cliArgs = Array(args[..<dashDashIdx])
            passThroughArgs = Array(args[(dashDashIdx + 1)...])
        }

        // Extract all positional installer paths without consuming flag values.
        let flagsWithValue: Set<String> = ["--bottle", "--name", "--engine", "--win", "--title", "--rung", "--steam-appid"]
        var installerRaws: [String] = []
        var idx = 0
        while idx < cliArgs.count {
            let arg = cliArgs[idx]
            if flagsWithValue.contains(arg) {
                idx += 2
                continue
            }
            if arg.hasPrefix("--") {
                idx += 1
                continue
            }
            installerRaws.append(arg)
            idx += 1
        }

        guard !installerRaws.isEmpty else {
            throw NotOverError.configurationInvalid(
                reason: "Usage: notover install <setup1.exe> [setup2.exe ...] [--auto-sequence] [--innoextract] [--bottle <uuid> | --name <bottle-name>] [--auto-add]"
            )
        }

        var installerURLs = installerRaws.map { URL(fileURLWithPath: $0).standardizedFileURL }
        if installerURLs.count == 1 && cliArgs.contains("--auto-sequence") {
            installerURLs = GameInstallerService.discoverSiblingInstallers(for: installerURLs[0])
        } else {
            installerURLs = GameInstallerService.orderInstallerSequence(installerURLs, preferredTitle: flagValue("--title", in: cliArgs))
        }
        let installerURL = installerURLs[0]
        let bottleService = BottleCloneService(paths: paths)
        let registry = EngineRegistryActor(paths: paths)
        let installerService = GameInstallerService(paths: paths)

        var bottle: BottleConfig
        let prefixURL: URL
        let engine: EngineManifest
        let engineRootURL: URL

        if let bottleStr = flagValue("--bottle", in: cliArgs) {
            guard let bottleId = UUID(uuidString: bottleStr) else {
                throw NotOverError.configurationInvalid(reason: "Invalid bottle UUID '\(bottleStr)'")
            }
            let loaded = try bottleService.loadBottle(id: bottleId)
            bottle = loaded.config
            prefixURL = loaded.prefixURL
            (engine, engineRootURL) = try await registry.engine(id: bottle.engineId)
        } else {
            let engineIdOpt = flagValue("--engine", in: cliArgs)
            let winRaw = flagValue("--win", in: cliArgs) ?? "win10"
            guard let winVer = WindowsVersion(rawValue: winRaw) else {
                throw NotOverError.configurationInvalid(reason: "Invalid Windows version '\(winRaw)'")
            }
            let bottleName = flagValue("--name", in: cliArgs)
                ?? "\(installerURL.deletingPathExtension().lastPathComponent) Bottle"
            (engine, engineRootURL) = try await (engineIdOpt != nil
                ? registry.engine(id: engineIdOpt!)
                : registry.defaultEngine())
            let created = try bottleService.createBottle(
                displayName: bottleName,
                engine: engine,
                engineRootURL: engineRootURL,
                windowsVersion: winVer
            )
            bottle = created.config
            prefixURL = created.prefixURL
        }

        let preSnapshot = installerService.snapshotDriveCExecutables(prefixURL: prefixURL)
        let preferredTitle = flagValue("--title", in: cliArgs)
        let traceLogs = cliArgs.contains("--trace")

        if cliArgs.contains("--innoextract") {
            guard let innoextractURL = GameInstallerService.findInnoextractExecutable() else {
                throw NotOverError.configurationInvalid(
                    reason: "Open-source 'innoextract' is not installed. Run 'brew install innoextract'."
                )
            }
            let folderTitle = preferredTitle ?? installerURL.deletingPathExtension().lastPathComponent
            let destDir = try installerService.defaultInstallTargetDirectory(prefixURL: prefixURL, title: folderTitle)
            for (stepIdx, stepURL) in installerURLs.enumerated() {
                print("[INNOEXTRACT] Step \(stepIdx + 1)/\(installerURLs.count): Unpacking '\(stepURL.lastPathComponent)' into '\(destDir.path)'...")
                let outputCallback: (@Sendable (String) -> Void)?
                if traceLogs {
                    outputCallback = { line in
                        print("[INNOEXTRACT] \(line)")
                    }
                } else {
                    outputCallback = nil
                }
                let exitCode = try await installerService.runInnoextract(
                    installerURL: stepURL,
                    destinationDirectoryURL: destDir,
                    innoextractURL: innoextractURL,
                    onOutputLine: outputCallback
                )
                print("[INNOEXTRACT] Step \(stepIdx + 1) exited=\(exitCode)")
                if exitCode != 0 {
                    throw NotOverError.configurationInvalid(reason: "innoextract failed with exit code \(exitCode) on '\(stepURL.lastPathComponent)'.")
                }
            }
        } else {
            if let vcSyncPlan = try? RegistrySynthesizer().prepareBottleRegistrySyncLaunchPlanIfNeeded(
                for: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            ) {
                _ = try? await WineProcessSupervisor().execute(plan: vcSyncPlan)
            }
            for (stepIdx, stepURL) in installerURLs.enumerated() {
                let prepared = try installerService.synthesizeInstallerLaunchPlan(
                    installerURL: stepURL,
                    additionalArguments: passThroughArgs,
                    bottle: &bottle,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRootURL,
                    bottleService: bottleService
                )
                var effectivePlan = prepared.plan
                if traceLogs {
                    effectivePlan.environment["WINEDEBUG"] = "+err,+warn"
                }
                bottle.installerRecord = BottleInstallerRecord(
                    installerPath: stepURL.path,
                    installerFileName: stepURL.lastPathComponent,
                    installerArguments: passThroughArgs.isEmpty ? nil : passThroughArgs,
                    usedInnoextract: false
                )
                try bottleService.saveBottle(bottle)

                print("[INSTALLER] Step \(stepIdx + 1)/\(installerURLs.count): Launching '\(stepURL.lastPathComponent)' inside bottle '\(bottle.displayName)' (\(bottle.bottleId.uuidString))")
                let logBuffer = LogRingBuffer(capacity: 2000)
                let streamTask: Task<Void, Never>? = traceLogs ? Task {
                    for await entry in await logBuffer.subscribe() {
                        print("[\(entry.source.rawValue.uppercased())] \(entry.line)")
                    }
                } : nil

                let summary = try await WineProcessSupervisor().execute(plan: effectivePlan, logBuffer: logBuffer)
                _ = await streamTask?.value

                if prepared.mappedTemporaryInstallerDrive {
                    try? installerService.cleanupTemporaryInstallerDriveMapping(
                        bottle: &bottle,
                        prefixURL: prefixURL,
                        bottleService: bottleService
                    )
                }

                print("[INSTALLER] Finished '\(stepURL.lastPathComponent)' exit=\(summary.exitCode) duration=\(summary.wallClockDurationMs)ms cleanReap=\(summary.reaperCleanShutdown)")
                if summary.exitCode != 0 {
                    if installerService.isInnoSetupInstaller(installerURL: stepURL) {
                        print("[HINT] Inno Setup detected and Wine setup exited \(summary.exitCode). Retry with '--innoextract --bottle \(bottle.bottleId.uuidString)' to unpack natively.")
                    }
                    break
                }
            }
        }

        let lastStepURL = installerURLs.last ?? installerURL
        let newCandidates = installerService.diffAndRankNewExecutables(
            before: preSnapshot,
            in: prefixURL,
            installerURL: lastStepURL,
            preferredTitle: preferredTitle
        )
        let displayList = newCandidates.isEmpty
            ? installerService.discoverAllUserExecutables(in: prefixURL, installerURL: lastStepURL, preferredTitle: preferredTitle)
            : newCandidates

        if displayList.isEmpty {
            print("[DISCOVERED] No executables found under \(prefixURL.appendingPathComponent("drive_c").path).")
            return
        }

        print("[DISCOVERED] Candidate executables in drive_c:")
        for (i, item) in displayList.enumerated() {
            let tag = item.isLikelyGameExecutable ? "game" : "helper"
            print("  [\(i)] (\(tag)) \(item.relativePath)")
        }

        if cliArgs.contains("--auto-add"),
           let best = displayList.first(where: \.isLikelyGameExecutable) ?? displayList.first {
            let title = preferredTitle ?? best.displayName
            let rung = flagValue("--rung", in: cliArgs) ?? "1"
            var addArgs = ["add", "--title", title, "--exe", best.url.path, "--bottle", bottle.bottleId.uuidString, "--rung", rung]
            if let appId = flagValue("--steam-appid", in: cliArgs) {
                addArgs.append(contentsOf: ["--steam-appid", appId])
            }
            try await runGame(args: addArgs, paths: paths)
        } else if let top = displayList.first(where: \.isLikelyGameExecutable) ?? displayList.first {
            let title = preferredTitle ?? top.displayName
            print("[NEXT] Register with:\n  notover game add --bottle \(bottle.bottleId.uuidString) --title \"\(title)\" --exe \"\(top.url.path)\"")
        }
    }

    // MARK: - Launch

    private static func runLaunch(args: [String], paths: AppPaths) async throws {
        var cliArgs = args
        var passThroughArgs: [String] = []
        if let dashDashIdx = args.firstIndex(of: "--") {
            cliArgs = Array(args[..<dashDashIdx])
            passThroughArgs = Array(args[(dashDashIdx + 1)...])
        }

        guard let query = cliArgs.first(where: { !$0.hasPrefix("--") }) else {
            throw NotOverError.configurationInvalid(reason: "Usage: notover run <game-uuid-or-title> [options]")
        }

        let store = GameCatalogStore(paths: paths)
        let games = try await store.listGames()
        let matchedGame: GameProfile
        if let uuid = UUID(uuidString: query), let exact = games.first(where: { $0.gameId == uuid }) {
            matchedGame = exact
        } else if let byTitle = games.first(where: { $0.title.localizedCaseInsensitiveContains(query) }) {
            matchedGame = byTitle
        } else {
            throw NotOverError.configurationInvalid(reason: "No registered game matching '\(query)'")
        }

        let bottleService = BottleCloneService(paths: paths)
        var (bottle, _, prefixURL) = try bottleService.loadBottle(id: matchedGame.bottleId)
        let registry = EngineRegistryActor(paths: paths)
        let (engine, engineRootURL) = try await registry.engine(id: bottle.engineId)

        var effectiveGame = matchedGame
        if let refreshedProfile = GraphicsRouter().refreshProfileIfNeeded(effectiveGame, engine: engine) {
            effectiveGame = refreshedProfile
            try? await store.saveGame(refreshedProfile)
        }
        if cliArgs.contains("--metal-hud") {
            effectiveGame.graphicsRoute.metalHudEnabled = true
        }
        if let rawBackend = flagValue("--backend", in: cliArgs) {
            guard let backend = GraphicsBackend(rawValue: rawBackend) else {
                throw NotOverError.configurationInvalid(reason: "Unknown backend '\(rawBackend)'")
            }
            effectiveGame.graphicsRoute.selectionMode = .manualOverride
            effectiveGame.graphicsRoute.backend = backend
        }
        if let rawIcd = flagValue("--icd", in: cliArgs) {
            guard let icd = VulkanICDChoice(rawValue: rawIcd) else {
                throw NotOverError.configurationInvalid(reason: "Unknown ICD '\(rawIcd)'")
            }
            effectiveGame.graphicsRoute.selectionMode = .manualOverride
            effectiveGame.graphicsRoute.vulkanIcd = icd
        }
        if !passThroughArgs.isEmpty {
            effectiveGame.launchArguments = (effectiveGame.launchArguments ?? []) + passThroughArgs
        }

        let traceLogs = cliArgs.contains("--trace")
        let recordBenchmark = cliArgs.contains("--record-benchmark")
        let timeoutSec = flagValue("--timeout", in: cliArgs).flatMap(Double.init)

        // Ensure scoped G: mapping covers the game's host folder when outside prefix and unmapped
        let exeURL = URL(fileURLWithPath: effectiveGame.executablePath).standardizedFileURL
        _ = try bottleService.ensureExecutableDirectoryMappedIfNeeded(
            for: exeURL,
            bottle: &bottle,
            prefixURL: prefixURL
        )

        let cliDisplayId = currentPointerDisplayId()
        var plan = try EnvironmentSynthesizer(paths: paths).synthesizeLaunchPlan(
            game: effectiveGame,
            bottle: bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRootURL,
            preferredDisplayId: cliDisplayId
        )
        if traceLogs {
            plan.environment["WINEDEBUG"] = "+err,+warn"
        }

        let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let slug = effectiveGame.title
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let logURL = paths.logsDirURL.appendingPathComponent("\(timestamp)-\(slug).log")
        let logBuffer = LogRingBuffer(capacity: 4000, logFileURL: logURL)

        let streamTask: Task<Void, Never>? = traceLogs ? Task {
            for await entry in await logBuffer.subscribe() {
                print("[\(entry.source.rawValue.uppercased())] \(entry.line)")
            }
        } : nil

        print("[LAUNCH] '\(effectiveGame.title)' via \(engine.engineId) | route=\(plan.graphicsRoute.backend.rawValue) | icd=\(plan.graphicsRoute.vulkanIcd.rawValue)")
        let supervisor = WineProcessSupervisor()
        if let vcSyncPlan = try? RegistrySynthesizer().prepareBottleRegistrySyncLaunchPlanIfNeeded(
            for: bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRootURL
        ) {
            _ = try? await supervisor.execute(plan: vcSyncPlan)
        }
        let summary = try await supervisor.execute(
            plan: plan,
            logBuffer: logBuffer,
            timeoutSeconds: timeoutSec
        )
        _ = await streamTask?.value

        print("[SUMMARY] exit=\(summary.exitCode) duration=\(summary.wallClockDurationMs)ms peakFootprint=\(String(format: "%.1f", summary.peakFootprintMb))MB cleanReap=\(summary.reaperCleanShutdown)")
        if let savedLog = summary.logFileURL {
            print("[LOG] \(savedLog.path)")
        }

        let intentionalTimeoutExit = summary.timedOut
        let benchmarkSuccess = (summary.exitCode == 0 || intentionalTimeoutExit) && summary.reaperCleanShutdown

        if recordBenchmark {
            var updated = matchedGame
            updated.latestBenchmark = BenchmarkRecord(
                recordedAtUtc: ISO8601DateFormatter().string(from: Date()),
                coldLaunchMs: summary.wallClockDurationMs,
                peakRssMb: summary.peakFootprintMb,
                cleanShutdownVerified: summary.reaperCleanShutdown,
                status: benchmarkSuccess ? .verifiedGold : .crashes
            )
            try await store.saveGame(updated)
        }

        if summary.exitCode != 0 && !intentionalTimeoutExit {
            Foundation.exit(summary.exitCode)
        }
    }

    // MARK: - Steam

    private static func runSteam(args: [String], paths: AppPaths) async throws {
        let sub = args.first ?? "list"
        let service = SteamIntegrationService()

        switch sub {
        case "list":
            let apps = try service.discoverInstalledApps()
            for app in apps {
                print("AppID \(app.appId) | \(app.name) | winExes=\(app.windowsExecutables.count) | path=\(app.installDirectoryURL.path)")
            }

        case "register-compat-tool":
            let selfExe = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            let dir = try service.registerCompatibilityTool(notoverExecutableURL: selfExe)
            print("[REGISTERED] Steam compatibility tool manifest written to \(dir.path)")

        case "install":
            let rest = Array(args.dropFirst())
            guard let appIdStr = rest.first(where: { !$0.hasPrefix("--") }),
                  let appId = Int(appIdStr) else {
                throw NotOverError.configurationInvalid(reason: "Usage: notover steam install <appid> [--qr | --user <username>] [--bottle <uuid>] [--engine <id>] [--title <title>] [--rung <0..5>]")
            }

            let authMode: SteamDepotAuthMode
            if let username = flagValue("--user", in: rest) {
                authMode = .usernameCached(username)
            } else if rest.contains("--qr") {
                authMode = .qrCode
            } else {
                authMode = .qrCode
            }

            let explicitBottleId = flagValue("--bottle", in: rest).flatMap(UUID.init(uuidString:))
            let explicitTitle = flagValue("--title", in: rest)
            let explicitEngineId = flagValue("--engine", in: rest)
            let bottleService = BottleCloneService(paths: paths)
            let registry = EngineRegistryActor(paths: paths)

            let targetBottle: BottleConfig
            let prefixURL: URL
            var createdBottleId: UUID?
            if let explicitBottleId {
                let loaded = try bottleService.loadBottle(id: explicitBottleId)
                targetBottle = loaded.config
                prefixURL = loaded.prefixURL
            } else {
                let (engine, engineRoot): (EngineManifest, URL)
                if let explicitEngineId {
                    (engine, engineRoot) = try await registry.engine(id: explicitEngineId)
                } else {
                    (engine, engineRoot) = try await registry.defaultEngine()
                }
                let bottleName = (explicitTitle?.isEmpty == false ? explicitTitle! : "Steam App \(appId)") + " Bottle"
                let created = try bottleService.createBottle(
                    displayName: bottleName,
                    engine: engine,
                    engineRootURL: engineRoot
                )
                targetBottle = created.config
                prefixURL = created.prefixURL
                createdBottleId = created.config.bottleId
            }

            let driveCURL = prefixURL.standardizedFileURL.appendingPathComponent("drive_c", isDirectory: true)
            let destDir = driveCURL
                .appendingPathComponent("Games", isDirectory: true)
                .appendingPathComponent("steam-\(appId)", isDirectory: true)
                .standardizedFileURL
            try paths.validateContainment(candidateURL: destDir, inside: driveCURL)

            let logBuffer = LogRingBuffer(capacity: 2000)
            let printer = Task {
                for await entry in await logBuffer.subscribe() {
                    print(entry.line)
                }
            }

            let exes: [URL]
            do {
                let installer = SteamDepotInstaller()
                exes = try await installer.downloadWindowsDepot(
                    appId: appId,
                    destinationDirectoryURL: destDir,
                    authMode: authMode,
                    logBuffer: logBuffer
                )
                _ = await printer.value
            } catch {
                if let createdBottleId {
                    try? bottleService.deleteBottle(id: createdBottleId)
                }
                await logBuffer.finishAllStreams()
                _ = await printer.value
                throw error
            }

            let installerService = GameInstallerService(paths: paths)
            guard let primaryExe = installerService.selectPrimaryExecutable(
                from: exes,
                relativeTo: destDir,
                preferredTitle: explicitTitle
            ) else {
                if let createdBottleId {
                    try? bottleService.deleteBottle(id: createdBottleId)
                }
                print("[DOWNLOADED] Depot stored in \(destDir.path), but no .exe was detected.")
                return
            }

            let title = explicitTitle ?? primaryExe.deletingPathExtension().lastPathComponent
            let rung = flagValue("--rung", in: rest).flatMap(Int.init) ?? 1
            try await runGame(
                args: [
                    "add",
                    "--title", title,
                    "--exe", primaryExe.path,
                    "--bottle", targetBottle.bottleId.uuidString,
                    "--steam-appid", String(appId),
                    "--rung", String(rung)
                ],
                paths: paths
            )

        default:
            throw NotOverError.configurationInvalid(reason: "Unknown steam subcommand '\(sub)'")
        }
    }

    // MARK: - Helpers

    private static func flagValue(_ flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else {
            return nil
        }
        return args[idx + 1]
    }

    private static func resolveEntitlementsPlist(explicit: URL?) -> URL? {
        if let explicit, FileManager.default.fileExists(atPath: explicit.path) {
            return explicit
        }
        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("contracts/entitlements.RuntimeHost.plist")
        if FileManager.default.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        let bundleCandidate = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/entitlements.RuntimeHost.plist")
        if FileManager.default.fileExists(atPath: bundleCandidate.path) {
            return bundleCandidate
        }
        return nil
    }
}
