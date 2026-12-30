import Foundation
import NotOverModels

public struct EnvironmentSynthesizer: Sendable {
    private static let allowUnsupportedAnticheatKey = "NOTOVER_ALLOW_UNSUPPORTED_ANTICHEAT"

    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func synthesizeLaunchPlan(
        game: GameProfile,
        bottle: BottleConfig,
        prefixURL: URL,
        engine: EngineManifest,
        engineRootURL: URL,
        preferredDisplayId: UInt32? = nil
    ) throws -> LaunchPlan {
        let standardizedPrefixURL = prefixURL.standardizedFileURL
        let resolvedEngine = engine.resolvedPaths(rootDirectory: engineRootURL)

        // Block kernel-level anti-cheat unless explicitly overridden.
        if game.peMetadata.detectedRuntimeTags.contains(.kernelAnticheatUnsupported) {
            let allowByGame = game.environmentOverrides?[Self.allowUnsupportedAnticheatKey] == "1"
            let allowByBottle = bottle.environmentOverrides[Self.allowUnsupportedAnticheatKey] == "1"
            let allowByHost = ProcessInfo.processInfo.environment[Self.allowUnsupportedAnticheatKey] == "1"
            if !(allowByGame || allowByBottle || allowByHost) {
                let exeName = URL(fileURLWithPath: game.executablePath).lastPathComponent
                throw NotOverError.kernelAntiCheatUnsupported(
                    executableName: exeName.isEmpty ? game.title : exeName,
                    indicator: RuntimeTag.kernelAnticheatUnsupported.rawValue
                )
            }
        }

        let targetExecutableURL = Self.resolveTargetURL(
            rawPath: game.executablePath,
            prefixURL: standardizedPrefixURL,
            driveMappings: bottle.driveMappings
        )
        let workingDirectoryURL: URL
        if let rawWorkingDir = game.workingDirectory, !rawWorkingDir.isEmpty {
            workingDirectoryURL = Self.resolveTargetURL(
                rawPath: rawWorkingDir,
                prefixURL: standardizedPrefixURL,
                driveMappings: bottle.driveMappings
            )
        } else {
            workingDirectoryURL = targetExecutableURL.deletingLastPathComponent()
        }

        let wineLoaderURL = resolvedEngine.preferredWineLoaderURL
        var env = resolvedEngine.baseRuntimeEnvironment(
            prefixURL: standardizedPrefixURL,
            syncPrimitive: bottle.syncPrimitive,
            wineDebug: "-all,err+module,err+ntoskrnl"
        )
        let wineLibURL = resolvedEngine.rootURL.appendingPathComponent("wine/lib").standardizedFileURL

        let gstFrameworkRootURL = wineLibURL
            .appendingPathComponent("GStreamer.framework/Versions/1.0", isDirectory: true)
            .standardizedFileURL
        let gstPluginsURL = gstFrameworkRootURL
            .appendingPathComponent("lib/gstreamer-1.0", isDirectory: true)
        if FileManager.default.fileExists(atPath: gstPluginsURL.path) {
            env["GST_PLUGIN_SYSTEM_PATH"] = gstPluginsURL.path
            let gstScannerURL = gstFrameworkRootURL
                .appendingPathComponent("libexec/gstreamer-1.0/gst-plugin-scanner", isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: gstScannerURL.path) {
                env["GST_PLUGIN_SCANNER"] = gstScannerURL.path
            }
            let gstCacheDirURL = paths.rootURL.appendingPathComponent("Caches/GStreamer", isDirectory: true)
            try? FileManager.default.createDirectory(at: gstCacheDirURL, withIntermediateDirectories: true)
            env["GST_REGISTRY_1_0"] = gstCacheDirURL
                .appendingPathComponent("\(engine.engineId)-registry.bin", isDirectory: false)
                .path
        }

        switch game.graphicsRoute.vulkanIcd {
        case .kosmickrisp:
            env["VK_ICD_FILENAMES"] = resolvedEngine.vulkanIcdJsonURL.path
        case .moltenvkFallback:
            env["VK_ICD_FILENAMES"] = (resolvedEngine.moltenVkFallbackIcdJsonURL ?? resolvedEngine.vulkanIcdJsonURL).path
        case .none:
            break
        }

        if game.graphicsRoute.metalHudEnabled {
            env["MTL_HUD_ENABLED"] = "1"
        }

        env["WINEDLLOVERRIDES"] = Self.synthesizeDllOverrides(for: game.graphicsRoute.backend)

        if bottle.shaderVaultEnabled {
            let gameKey: String
            if let appId = game.steamIntegration.steamAppId, appId > 0 {
                gameKey = "steam-\(appId)"
            } else {
                gameKey = game.gameId.uuidString.lowercased()
            }
            let vaultEnv = try ShaderVaultManager(paths: paths).prepareVaultEnvironment(
                gameKey: gameKey,
                mesaVersion: engine.components.vulkanDriver.version
            )
            for (key, value) in vaultEnv {
                env[key] = value
            }
        }

        var steamAppIdToWrite: Int?
        switch game.steamIntegration.mode {
        case .appidFileOnly:
            if let appId = game.steamIntegration.steamAppId {
                env["SteamAppId"] = String(appId)
                env["SteamGameId"] = String(appId)
                steamAppIdToWrite = appId
            }
        case .nativeMacosSteamShim:
            if let appId = game.steamIntegration.steamAppId {
                env["SteamAppId"] = String(appId)
                env["SteamGameId"] = String(appId)
            }
        case .none:
            break
        }

        let qol = bottle.qolConfig
        let sensScaleStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), qol.clampedMouseSensitivity)
        env["NOTOVER_MOUSE_SENSITIVITY"] = sensScaleStr
        env["NOTOVER_MOUSE_SENSITIVITY_CAPTURED_ONLY"] = qol.mouseSensitivityCapturedOnly ? "1" : "0"
        env["NOTOVER_KEEP_DISPLAY_AWAKE"] = qol.keepDisplayAwake ? "1" : "0"

        switch qol.displayMonitorPreference {
        case .followLaunchMonitor:
            if let preferredDisplayId, preferredDisplayId > 0 {
                env["NOTOVER_PRIMARY_DISPLAY_ID"] = String(preferredDisplayId)
            }
        case .specific:
            if let displayId = qol.preferredDisplayId, displayId > 0 {
                env["NOTOVER_PRIMARY_DISPLAY_ID"] = String(displayId)
            }
        case .macosPrimary:
            break
        }

        if let maxFps = qol.preferredMaxFps, maxFps > 0, game.graphicsRoute.backend == .dxvkD3d9 {
            env["DXVK_FRAME_RATE"] = String(maxFps)
        }

        // Bottle overrides, followed by per-game overrides (highest precedence).
        for (key, value) in bottle.environmentOverrides {
            env[key] = value
        }
        if let gameOverrides = game.environmentOverrides {
            for (key, value) in gameOverrides {
                env[key] = value
            }
        }

        if game.graphicsRoute.metalFxSpatialScale > 1.0 {
            env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] ?? "1"
            Self.appendDxmtConfigSetting(
                key: "d3d11.metalSpatialUpscaleFactor",
                value: "\(game.graphicsRoute.metalFxSpatialScale)",
                into: &env
            )
        }

        if game.graphicsRoute.backend == .dxmtD3d11 {
            if let maxFps = qol.preferredMaxFps, maxFps > 0 {
                Self.appendDxmtConfigSetting(
                    key: "d3d11.preferredMaxFrameRate",
                    value: "\(maxFps)",
                    into: &env
                )
            }
            if qol.forceSdr {
                Self.appendDxmtConfigSetting(
                    key: "dxgi.forceSDR",
                    value: "True",
                    into: &env
                )
            }
        }

        var dllStagingRules = Self.synthesizeDLLStagingRules(
            backend: game.graphicsRoute.backend,
            resolvedEngine: resolvedEngine,
            prefixURL: standardizedPrefixURL
        )

        let windowsDosPath = Self.resolveWindowsDosPath(
            for: targetExecutableURL,
            prefixURL: standardizedPrefixURL,
            driveMappings: bottle.driveMappings
        )

        var resolvedTargetExecutableURL = targetExecutableURL
        var resolvedWindowsExecutablePath = windowsDosPath
        var resolvedWorkingDirectoryURL = workingDirectoryURL
        var resolvedArguments = game.launchArguments ?? []

        let steamExeURL = standardizedPrefixURL
            .appendingPathComponent("drive_c/Program Files (x86)/Steam/steam.exe", isDirectory: false)
        if game.peMetadata.detectedRuntimeTags.contains(.steamstubDrm),
           bottle.installedVerbs.contains("steam_client"),
           let appId = game.steamIntegration.steamAppId,
           FileManager.default.fileExists(atPath: steamExeURL.path) {
            resolvedTargetExecutableURL = steamExeURL
            resolvedWindowsExecutablePath = "C:\\Program Files (x86)\\Steam\\steam.exe"
            resolvedWorkingDirectoryURL = steamExeURL.deletingLastPathComponent()
            resolvedArguments = ["-no-cef-sandbox", "-nochatui", "-nofriendsui", "-cef-disable-gpu", "-cef-disable-gpu-compositing", "-applaunch", String(appId)] + resolvedArguments
            let existingOverrides = env["WINEDLLOVERRIDES"] ?? ""
            if !existingOverrides.contains("gameoverlayrenderer") {
                env["WINEDLLOVERRIDES"] = existingOverrides.isEmpty
                    ? "gameoverlayrenderer,gameoverlayrenderer64="
                    : "\(existingOverrides);gameoverlayrenderer,gameoverlayrenderer64="
            }
        } else if env["NOTOVER_USE_STEAM_WRAPPER"] != "0",
                  game.peMetadata.detectedRuntimeTags.contains(.protonSteamWrapper)
                    || env["NOTOVER_USE_STEAM_WRAPPER"] == "1" {
            // Match Proton/umu behavior: games using HoYoKProtect/MHYPBase skip the Windows kernel driver
            // init when started through steam.exe with Proton/SteamOS environment signaling.
            env["SteamOS"] = env["SteamOS"] ?? "1"
            env["SteamDeck"] = env["SteamDeck"] ?? "1"
            env["SteamTenfoot"] = env["SteamTenfoot"] ?? "1"
            env["WINE_DISABLE_VULKAN_OPWR"] = env["WINE_DISABLE_VULKAN_OPWR"] ?? "1"
            let protonGameId = env["SteamGameId"] ?? game.steamIntegration.steamAppId.map(String.init) ?? "umu-genshin"
            env["SteamGameId"] = protonGameId
            env["SteamAppId"] = env["SteamAppId"] ?? protonGameId

            let steamHelperCandidates = [
                paths.rootURL.appendingPathComponent("SteamShim/x64/steam.exe", isDirectory: false),
                Bundle.main.resourceURL?.appendingPathComponent("SteamShim/x64/steam.exe", isDirectory: false)
            ].compactMap { $0 }

            if let steamHelperURL = steamHelperCandidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                dllStagingRules.append(DLLStagingRule(
                    sourceURL: steamHelperURL,
                    destinationSubdirectory: "drive_c/windows/system32",
                    dllFileName: "steam.exe"
                ))
                resolvedTargetExecutableURL = steamHelperURL
                resolvedWindowsExecutablePath = "C:\\windows\\system32\\steam.exe"
                resolvedWorkingDirectoryURL = workingDirectoryURL
                resolvedArguments = [windowsDosPath ?? targetExecutableURL.path] + resolvedArguments
            }
        } else if game.peMetadata.detectedRuntimeTags.contains(.chromiumEmbedded) {
            // DXMT currently rejects cross-process D3D11 swapchains; keeping Chromium's GPU thread
            // in-process allows ANGLE to render directly into the parent window's HWND on Metal.
            if game.graphicsRoute.backend == .dxmtD3d11,
               !Self.containsAnyArgument(["--in-process-gpu", "--disable-gpu"], in: resolvedArguments) {
                resolvedArguments.append("--in-process-gpu")
            }
            if !Self.containsAnyArgument(["--no-sandbox"], in: resolvedArguments) {
                resolvedArguments.append("--no-sandbox")
            }
        }

        return LaunchPlan(
            gameId: game.gameId,
            title: game.title,
            bottleId: bottle.bottleId,
            engineId: engine.engineId,
            translationProfile: engine.translationProfile,
            prefixURL: standardizedPrefixURL,
            wineExecutableURL: wineLoaderURL,
            wineserverExecutableURL: resolvedEngine.wineserverBinaryURL,
            targetExecutableURL: resolvedTargetExecutableURL,
            windowsExecutablePath: resolvedWindowsExecutablePath,
            workingDirectoryURL: resolvedWorkingDirectoryURL,
            arguments: resolvedArguments,
            environment: env,
            dllStagingRules: dllStagingRules,
            steamAppIdToWrite: steamAppIdToWrite,
            graphicsRoute: game.graphicsRoute
        )
    }

    // MARK: - Private Helpers

    private static func synthesizeDllOverrides(for backend: GraphicsBackend) -> String {
        let base = "mscoree,mshtml="
        switch backend {
        case .dxmtD3d11:
            return "\(base);d3d11,d3d10core,dxgi,winemetal=b,n"
        case .dxvkD3d9:
            return "\(base);d3d9,d3d8=n,b"
        case .d9mtD3d9:
            return "\(base);d3d9=n,b"
        case .vkd3dProtonD3d12:
            return "\(base);d3d12,d3d12core=n,b"
        case .winevulkanPassthrough, .zinkOpengl, .wined3dVulkan, .gdiSoftware:
            return base
        }
    }

    private static func synthesizeDLLStagingRules(
        backend: GraphicsBackend,
        resolvedEngine: ResolvedEnginePaths,
        prefixURL: URL
    ) -> [DLLStagingRule] {
        let sourceDirURL: URL?
        let candidateDLLs: [String]

        switch backend {
        case .dxmtD3d11:
            // DXMT builtin DLLs are installed directly into wine/lib/wine/{aarch64,x86_64,i386}-windows
            // by assemble-engine-bundle.sh and resolved via Wine's builtin search path (d3d11,...=b,n).
            // Only stage into system32/syswow64 when an engine ships native-only x64/x32 overrides.
            guard let dllRootURL = resolvedEngine.dxmtDllDirURL else { return [] }
            let fm = FileManager.default
            if fm.fileExists(atPath: dllRootURL.appendingPathComponent("aarch64-windows").path)
                || fm.fileExists(atPath: dllRootURL.appendingPathComponent("x86_64-windows").path) {
                return []
            }
            sourceDirURL = dllRootURL
            candidateDLLs = ["d3d11.dll", "d3d10core.dll", "dxgi.dll"]
        case .dxvkD3d9:
            sourceDirURL = resolvedEngine.dxvkDllDirURL
            candidateDLLs = ["d3d9.dll", "d3d8.dll"]
        case .d9mtD3d9:
            sourceDirURL = resolvedEngine.d9mtDllDirURL
            candidateDLLs = ["d3d9.dll"]
        case .vkd3dProtonD3d12:
            sourceDirURL = resolvedEngine.vkd3dProtonDllDirURL
            candidateDLLs = ["d3d12.dll", "d3d12core.dll"]
        case .winevulkanPassthrough, .zinkOpengl, .wined3dVulkan, .gdiSoftware:
            return []
        }

        guard let dllRootURL = sourceDirURL else {
            return []
        }

        let fm = FileManager.default
        let syswow64Present = fm.fileExists(
            atPath: prefixURL.appendingPathComponent("drive_c/windows/syswow64").path
        )

        let x64DirURL = dllRootURL.appendingPathComponent("x64", isDirectory: true)
        let x32DirURL = dllRootURL.appendingPathComponent("x32", isDirectory: true)

        let existingX64DLLs = candidateDLLs.filter {
            fm.fileExists(atPath: x64DirURL.appendingPathComponent($0).path)
        }
        let existingFlatDLLs = candidateDLLs.filter {
            fm.fileExists(atPath: dllRootURL.appendingPathComponent($0).path)
        }
        let existingX32DLLs = candidateDLLs.filter {
            fm.fileExists(atPath: x32DirURL.appendingPathComponent($0).path)
        }

        let hasOnDiskArtifacts = !existingX64DLLs.isEmpty || !existingFlatDLLs.isEmpty || !existingX32DLLs.isEmpty
        var rules: [DLLStagingRule] = []

        if hasOnDiskArtifacts {
            if !existingX64DLLs.isEmpty {
                for dll in existingX64DLLs {
                    rules.append(
                        DLLStagingRule(
                            sourceURL: x64DirURL.appendingPathComponent(dll),
                            destinationSubdirectory: "drive_c/windows/system32",
                            dllFileName: dll
                        )
                    )
                }
            } else {
                for dll in existingFlatDLLs {
                    rules.append(
                        DLLStagingRule(
                            sourceURL: dllRootURL.appendingPathComponent(dll),
                            destinationSubdirectory: "drive_c/windows/system32",
                            dllFileName: dll
                        )
                    )
                }
            }

            if syswow64Present {
                for dll in existingX32DLLs {
                    rules.append(
                        DLLStagingRule(
                            sourceURL: x32DirURL.appendingPathComponent(dll),
                            destinationSubdirectory: "drive_c/windows/syswow64",
                            dllFileName: dll
                        )
                    )
                }
            }
        } else if !fm.fileExists(atPath: dllRootURL.path) {
            // Pure manifest / virtual path synthesis when engine artifacts are not materialized on disk.
            for dll in candidateDLLs {
                rules.append(
                    DLLStagingRule(
                        sourceURL: x64DirURL.appendingPathComponent(dll),
                        destinationSubdirectory: "drive_c/windows/system32",
                        dllFileName: dll
                    )
                )
            }
            if syswow64Present {
                for dll in candidateDLLs {
                    rules.append(
                        DLLStagingRule(
                            sourceURL: x32DirURL.appendingPathComponent(dll),
                            destinationSubdirectory: "drive_c/windows/syswow64",
                            dllFileName: dll
                        )
                    )
                }
            }
        }

        return rules
    }

    public static func resolveWindowsDosPath(
        for targetURL: URL,
        prefixURL: URL,
        driveMappings: [String: String]?
    ) -> String? {
        let targetPath = targetURL.standardizedFileURL.path
        let driveCPath = prefixURL.appendingPathComponent("drive_c", isDirectory: true).standardizedFileURL.path
        let driveCPrefix = driveCPath.hasSuffix("/") ? driveCPath : "\(driveCPath)/"
        if targetPath.hasPrefix(driveCPrefix) {
            let rel = String(targetPath.dropFirst(driveCPrefix.count))
            return "C:\\" + rel.replacingOccurrences(of: "/", with: "\\")
        }

        if let driveMappings {
            let sortedMappings = driveMappings
                .map { (drive: $0.key, hostPath: URL(fileURLWithPath: $0.value).standardizedFileURL.path) }
                .sorted { $0.hostPath.count > $1.hostPath.count }

            for mapping in sortedMappings {
                let normalizedHostPrefix = mapping.hostPath.hasSuffix("/")
                    ? mapping.hostPath
                    : "\(mapping.hostPath)/"
                if targetPath.hasPrefix(normalizedHostPrefix) {
                    let rel = String(targetPath.dropFirst(normalizedHostPrefix.count))
                    let driveLetter = mapping.drive.trimmingCharacters(in: CharacterSet(charactersIn: ":")).uppercased()
                    return "\(driveLetter):\\" + rel.replacingOccurrences(of: "/", with: "\\")
                }
            }
        }

        return nil
    }

    private static func resolveTargetURL(
        rawPath: String,
        prefixURL: URL,
        driveMappings: [String: String]?
    ) -> URL {
        if rawPath.hasPrefix("/") {
            return URL(fileURLWithPath: rawPath).standardizedFileURL
        }

        let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
        if normalized.count >= 3 {
            let prefixChars = Array(normalized.prefix(3))
            if prefixChars[1] == ":" && prefixChars[2] == "/" {
                let driveKey = "\(prefixChars[0].lowercased()):"
                let remainder = String(normalized.dropFirst(3))
                if driveKey == "c:" {
                    return prefixURL
                        .appendingPathComponent("drive_c", isDirectory: true)
                        .appendingPathComponent(remainder)
                        .standardizedFileURL
                }
                if let mapped = driveMappings?.first(where: { $0.key.lowercased() == driveKey })?.value {
                    return URL(fileURLWithPath: mapped, isDirectory: true)
                        .appendingPathComponent(remainder)
                        .standardizedFileURL
                }
            }
        }

        return prefixURL.appendingPathComponent(normalized).standardizedFileURL
    }

    private static func containsAnyArgument(_ candidates: [String], in arguments: [String]) -> Bool {
        arguments.contains { arg in
            candidates.contains { candidate in
                arg.caseInsensitiveCompare(candidate) == .orderedSame
            }
        }
    }

    private static func appendDxmtConfigSetting(key: String, value: String, into env: inout [String: String]) {
        let entry = "\(key)=\(value)"
        if let existing = env["DXMT_CONFIG"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            if !existing.contains(key) {
                env["DXMT_CONFIG"] = "\(existing);\(entry)"
            }
        } else {
            env["DXMT_CONFIG"] = entry
        }
    }
}
