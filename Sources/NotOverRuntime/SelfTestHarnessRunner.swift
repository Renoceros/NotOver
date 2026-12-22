import Foundation
import NotOverCore
import NotOverModels

/// Structured result of running the bundled `notover_test.exe` verification harness.
public struct SelfTestHarnessReport: Sendable, Equatable {
    public let passed: Bool
    public let engineId: String
    public let executablePath: String
    public let exitCode: Int32
    public let elapsedMs: Int
    public let cleanReap: Bool
    public let markerLine: String?
    public let failureReason: String?

    public init(
        passed: Bool,
        engineId: String,
        executablePath: String,
        exitCode: Int32,
        elapsedMs: Int,
        cleanReap: Bool,
        markerLine: String?,
        failureReason: String?
    ) {
        self.passed = passed
        self.engineId = engineId
        self.executablePath = executablePath
        self.exitCode = exitCode
        self.elapsedMs = elapsedMs
        self.cleanReap = cleanReap
        self.markerLine = markerLine
        self.failureReason = failureReason
    }
}

/// Runs the <32 KB Win32 `notover_test.exe` self-test inside an isolated temporary bottle.
public struct SelfTestHarnessRunner: Sendable {
    public init() {}

    /// Finds `notover_test.exe` in `AppPaths.probesDirURL` or inside a bundled `.app` Resources folder.
    public func resolveTestExecutableURL(
        paths: AppPaths,
        bundleResourceURL: URL? = Bundle.main.resourceURL
    ) -> URL? {
        let candidates = [
            paths.probesDirURL.appendingPathComponent("notover_test.exe", isDirectory: false),
            paths.probesDirURL.appendingPathComponent("test.exe", isDirectory: false),
            bundleResourceURL?.appendingPathComponent("Probes/notover_test.exe", isDirectory: false),
            bundleResourceURL?.appendingPathComponent("Probes/test.exe", isDirectory: false)
        ].compactMap { $0 }

        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) || FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Builds a deterministic `LaunchPlan` for `notover_test.exe` with Z: quarantine and Steam signals enabled.
    public func buildSelfTestPlan(
        executableURL: URL,
        prefixURL: URL,
        engine: EngineManifest,
        engineRootURL: URL,
        paths: AppPaths
    ) throws -> LaunchPlan {
        let peMeta = PEMetadata(
            machine: .x86_64,
            is64Bit: true,
            subsystem: .windowsGui,
            sectionAlignmentBytes: 4096,
            importedGraphicsApis: [.d3d11, .dxgi],
            detectedRuntimeTags: []
        )
        let route = GraphicsRoute(
            selectionMode: .manualOverride,
            backend: .dxmtD3d11,
            vulkanIcd: .none,
            metalHudEnabled: false
        )
        let bottle = BottleConfig(
            bottleId: UUID(),
            displayName: "NotOver Self-Test Harness",
            engineId: engine.engineId,
            driveMappings: ["g:": executableURL.deletingLastPathComponent().path]
        )
        let profile = GameProfile(
            gameId: UUID(),
            title: "NotOver Self-Test (notover_test.exe)",
            bottleId: bottle.bottleId,
            executablePath: "G:\\\(executableURL.lastPathComponent)",
            ladderRung: 0,
            peMetadata: peMeta,
            graphicsRoute: route,
            environmentOverrides: [
                "SteamOS": "1",
                "SteamDeck": "1",
                "SteamGameId": "0",
                "SteamAppId": "0",
                "NOTOVER_REQUIRE_Z_QUARANTINE": "1"
            ]
        )
        return try EnvironmentSynthesizer(paths: paths).synthesizeLaunchPlan(
            game: profile,
            bottle: bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRootURL
        )
    }

    /// Clones a disposable prefix, executes `notover_test.exe`, and verifies clean exit and zero-orphan reap.
    public func run(
        paths: AppPaths,
        engineOverrideId: String? = nil,
        timeoutSeconds: Double = 30,
        logBuffer: LogRingBuffer = LogRingBuffer()
    ) async throws -> SelfTestHarnessReport {
        guard let testExeURL = resolveTestExecutableURL(paths: paths) else {
            throw NotOverError.fileNotFound(
                path: paths.probesDirURL.appendingPathComponent("notover_test.exe").path
            )
        }

        let registry = EngineRegistryActor(paths: paths)
        let selected: (manifest: EngineManifest, rootURL: URL)
        if let overrideId = engineOverrideId {
            selected = try await registry.engine(id: overrideId)
        } else {
            selected = try await registry.defaultEngine()
        }

        let resolved = selected.manifest.resolvedPaths(rootDirectory: selected.rootURL)
        let cloneService = BottleCloneService(paths: paths)
        let created = try cloneService.createBottle(
            displayName: "NotOver Self-Test Harness",
            engine: selected.manifest,
            engineRootURL: selected.rootURL,
            gameDirectoryToMap: testExeURL.deletingLastPathComponent()
        )
        let tempBottleId = created.config.bottleId
        let tempPrefixURL = created.prefixURL
        defer { try? FileManager.default.removeItem(at: created.bottleRootURL) }

        let bundleLoaderURL = resolved.unixLibDirURL
            .appendingPathComponent("wine.app/Contents/MacOS/wine", isDirectory: false)
        let loaderPath = FileManager.default.isExecutableFile(atPath: bundleLoaderURL.path)
            ? bundleLoaderURL.path
            : resolved.wineBinaryURL.path

        let supervisor = WineProcessSupervisor()
        let bootRoute = GraphicsRoute(
            selectionMode: .manualOverride,
            backend: .gdiSoftware,
            vulkanIcd: .none
        )
        let bootPlan = LaunchPlan(
            gameId: tempBottleId,
            title: "NotOver Self-Test Init",
            bottleId: tempBottleId,
            engineId: selected.manifest.engineId,
            translationProfile: selected.manifest.translationProfile,
            prefixURL: tempPrefixURL,
            wineExecutableURL: resolved.wineBinaryURL,
            wineserverExecutableURL: resolved.wineserverBinaryURL,
            targetExecutableURL: resolved.winebootBinaryURL,
            windowsExecutablePath: "wineboot",
            workingDirectoryURL: tempPrefixURL,
            arguments: ["-u"],
            environment: [
                "HOME": NSHomeDirectory(),
                "USER": ProcessInfo.processInfo.userName,
                "TMPDIR": NSTemporaryDirectory(),
                "PATH": "\(resolved.wineBinaryURL.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin",
                "WINEPREFIX": tempPrefixURL.path,
                "WINELOADER": loaderPath,
                "WINESERVER": resolved.wineserverBinaryURL.path,
                "WINEDLLOVERRIDES": "mscoree,mshtml=",
                "WINEDEBUG": "-all"
            ],
            graphicsRoute: bootRoute
        )
        _ = try? await supervisor.execute(
            plan: bootPlan,
            logBuffer: logBuffer,
            timeoutSeconds: 30,
            waitForPrefixChildren: false
        )

        let plan = try buildSelfTestPlan(
            executableURL: testExeURL,
            prefixURL: tempPrefixURL,
            engine: selected.manifest,
            engineRootURL: selected.rootURL,
            paths: paths
        )
        let summary = try await supervisor.execute(
            plan: plan,
            logBuffer: logBuffer,
            timeoutSeconds: timeoutSeconds,
            waitForPrefixChildren: false
        )
        let entries = await logBuffer.snapshot()
        let marker = entries.last { $0.line.contains("[PASS] notover_test") }?.line
        let passed = summary.exitCode == 0 && marker != nil && summary.reaperCleanShutdown
        let tail = entries.suffix(8).map(\.line).joined(separator: " | ")
        let reason: String? = passed ? nil : "exit=\(summary.exitCode) marker=\(marker != nil) cleanReap=\(summary.reaperCleanShutdown) log=[\(tail)]"
        return SelfTestHarnessReport(
            passed: passed,
            engineId: selected.manifest.engineId,
            executablePath: testExeURL.path,
            exitCode: summary.exitCode,
            elapsedMs: summary.wallClockDurationMs,
            cleanReap: summary.reaperCleanShutdown,
            markerLine: marker,
            failureReason: reason
        )
    }
}
