import CryptoKit
import Foundation
import Testing
import NotOverModels
import NotOverPE
@testable import NotOverCore

@Suite("NotOverCore Storage, Routing, and Environment Suite")
struct NotOverCoreTests {

    private func withTemporaryAppPaths(_ body: (AppPaths, URL) async throws -> Void) async throws {
        let sandboxURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotOverCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandboxURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandboxURL) }

        let appRoot = sandboxURL.appendingPathComponent("AppSupportNotOver", isDirectory: true)
        let paths = AppPaths(rootURL: appRoot)
        try paths.ensureDirectoriesExist()
        try await body(paths, sandboxURL)
    }

    private func makeTestEngineManifest(
        engineId: String = "wine-11.21-arm64ec-fex-2611-r1",
        profile: TranslationProfile = .arm64ecFex,
        schemaVersion: String = EngineManifest.currentSchemaVersion,
        fossVerified: Bool = true,
        includeDxmt: Bool = true,
        includeDxvk: Bool = true,
        includeVkd3d: Bool = true,
        includeD9mt: Bool = false
    ) -> EngineManifest {
        let component = { (name: String, ver: String, license: SPDXLicense) in
            ComponentDescriptor(
                name: name,
                version: ver,
                spdxLicense: license,
                upstreamRepo: "https://example.org/\(name)",
                commitOrTag: ver,
                peArch: .arm64ec
            )
        }

        return EngineManifest(
            schemaVersion: schemaVersion,
            engineId: engineId,
            displayName: "Test Engine \(engineId)",
            version: "11.21.0",
            buildDateUtc: "2026-11-30T03:00:00Z",
            translationProfile: profile,
            provenance: EngineProvenance(
                fossOnlyVerified: fossVerified,
                builderRecipeCommit: "abcdef1234567",
                archiveSha256: String(repeating: "b", count: 64)
            ),
            components: EngineComponents(
                wine: component("wine", "11.21", .lgpl2_1OrLater),
                cpuTranslator: component("FEX-darwin", "2611.1", .mit),
                vulkanDriver: ComponentDescriptor(
                    name: "KosmicKrisp",
                    version: "26.3.0",
                    spdxLicense: .mit,
                    upstreamRepo: "https://gitlab.freedesktop.org/mesa/mesa",
                    commitOrTag: "mesa-26.3.0",
                    peArch: .machoArm64
                ),
                graphicsTranslators: GraphicsTranslatorsSpec(
                    dxmt: includeDxmt ? component("DXMT", "0.80", .mit) : nil,
                    dxvk: includeDxvk ? component("DXVK", "3.2", .zlib) : nil,
                    vkd3dProton: includeVkd3d ? component("vkd3d-proton", "2.14", .lgpl2_1OrLater) : nil,
                    d9mt: includeD9mt ? component("D9MT", "0.2", .lgpl2_1OrLater) : nil
                )
            ),
            paths: EnginePaths(
                wineBinary: "wine/bin/wine",
                wineserverBinary: "wine/bin/wineserver",
                winebootBinary: "wine/bin/wineboot",
                unixLibDir: "wine/lib/wine/aarch64-unix",
                fexArm64ecDll: "fex/xtajit64.dll",
                fexWow64Dll: "fex/xtajit.dll",
                vulkanIcdJson: "graphics/icd/kosmickrisp_icd.json",
                moltenVkFallbackIcdJson: "graphics/icd/moltenvk_icd.json",
                dxmtDllDir: includeDxmt ? "graphics/dxmt" : nil,
                dxvkDllDir: includeDxvk ? "graphics/dxvk" : nil,
                vkd3dProtonDllDir: includeVkd3d ? "graphics/vkd3d-proton" : nil,
                d9mtDllDir: includeD9mt ? "graphics/d9mt" : nil,
                goldenTemplatePrefixDir: "template-prefix"
            ),
            requiredEntitlements: [.allowJit, .allowUnsignedExecutableMemory, .disableLibraryValidation]
        )
    }

    // MARK: - AppPaths Containment & Symlink Escape Tests

    @Test("AppPaths creates standard directories and blocks lexical + symlink path escapes")
    func appPathsContainmentAndSymlinkProtection() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            #expect(fm.fileExists(atPath: paths.enginesDirURL.path))
            #expect(fm.fileExists(atPath: paths.bottlesDirURL.path))
            #expect(fm.fileExists(atPath: paths.profilesDirURL.path))
            #expect(fm.fileExists(atPath: paths.shaderVaultDirURL.path))
            #expect(fm.fileExists(atPath: paths.logsDirURL.path))

            // Valid child path (even before creation)
            let validChild = paths.bottlesDirURL.appendingPathComponent("valid-bottle/bottle.json")
            try paths.validateContainment(candidateURL: validChild, inside: paths.bottlesDirURL)

            // Lexical .. traversal escape
            let dotDotEscape = paths.bottlesDirURL.appendingPathComponent("../../outside.txt")
            #expect(throws: NotOverError.self) {
                try paths.validateContainment(candidateURL: dotDotEscape, inside: paths.bottlesDirURL)
            }

            // Sibling prefix collision (/Bottles-evil vs /Bottles)
            let siblingCollision = URL(fileURLWithPath: paths.bottlesDirURL.path + "-evil/file.txt")
            #expect(throws: NotOverError.self) {
                try paths.validateContainment(candidateURL: siblingCollision, inside: paths.bottlesDirURL)
            }

            // Symlink inside Bottles pointing to outside directory
            let outsideDir = sandboxURL.appendingPathComponent("OutsideSecret", isDirectory: true)
            try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)

            let sneakyLink = paths.bottlesDirURL.appendingPathComponent("sneaky-link")
            try fm.createSymbolicLink(atPath: sneakyLink.path, withDestinationPath: outsideDir.path)

            #expect(throws: NotOverError.self) {
                try paths.validateContainment(candidateURL: sneakyLink, inside: paths.bottlesDirURL)
            }

            // Dangling symlink pointing outside
            let danglingLink = paths.bottlesDirURL.appendingPathComponent("dangling-link")
            try fm.createSymbolicLink(
                atPath: danglingLink.path,
                withDestinationPath: sandboxURL.appendingPathComponent("NonExistentOutside").path
            )
            #expect(throws: NotOverError.self) {
                try paths.validateContainment(candidateURL: danglingLink, inside: paths.bottlesDirURL)
            }
        }
    }

    // MARK: - EngineRegistryActor Tests

    @Test("EngineRegistryActor discovers engines, prefers arm64ec-fex, and validates schemaVersion")
    func engineRegistryDiscoveryAndDefaultSelection() async throws {
        try await withTemporaryAppPaths { paths, _ in
            let registry = EngineRegistryActor(paths: paths)
            #expect(try await registry.discoverEngines().isEmpty)
            await #expect(throws: NotOverError.engineNotFound(engineId: "default")) {
                _ = try await registry.defaultEngine()
            }

            // Install diagnostic Rosetta engine first
            let rosettaManifest = makeTestEngineManifest(
                engineId: "wine-11.21-rosetta-diag",
                profile: .x86_64RosettaDiagnostic
            )
            let rosettaDir = paths.enginesDirURL.appendingPathComponent("01-rosetta", isDirectory: true)
            try FileManager.default.createDirectory(at: rosettaDir, withIntermediateDirectories: true)
            try JSONEncoder().encode(rosettaManifest).write(to: rosettaDir.appendingPathComponent("manifest.json"))

            // Fallback when arm64ec-fex is not yet installed
            let fallbackDefault = try await registry.defaultEngine()
            #expect(fallbackDefault.manifest.engineId == "wine-11.21-rosetta-diag")

            // Install primary arm64ec-fex engine
            let arm64ecManifest = makeTestEngineManifest(
                engineId: "wine-11.21-arm64ec-fex",
                profile: .arm64ecFex
            )
            let arm64ecDir = paths.enginesDirURL.appendingPathComponent("02-arm64ec", isDirectory: true)
            try FileManager.default.createDirectory(at: arm64ecDir, withIntermediateDirectories: true)
            try JSONEncoder().encode(arm64ecManifest).write(to: arm64ecDir.appendingPathComponent("manifest.json"))

            let primaryDefault = try await registry.defaultEngine()
            #expect(primaryDefault.manifest.engineId == "wine-11.21-arm64ec-fex")

            let lookedUp = try await registry.engine(id: "wine-11.21-rosetta-diag")
            #expect(lookedUp.rootURL == rosettaDir.standardizedFileURL)

            // Schema mismatch rejection
            let badSchemaManifest = makeTestEngineManifest(
                engineId: "wine-bad-schema",
                schemaVersion: "2.0.0"
            )
            let badDir = paths.enginesDirURL.appendingPathComponent("03-bad", isDirectory: true)
            try FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
            try JSONEncoder().encode(badSchemaManifest).write(to: badDir.appendingPathComponent("manifest.json"))

            await #expect(throws: NotOverError.schemaMismatch(expected: "1.0.0", actual: "2.0.0")) {
                _ = try await registry.discoverEngines()
            }
        }
    }

    // MARK: - BottleCloneService APFS CoW, Z:\ Quarantine, G:\ Mapping, and Containment

    @Test("BottleCloneService clones Golden Prefix via APFS clonefile(2) in < 50ms, strips Z:, maps G:, and blocks symlink delete escape")
    func bottleCloneServiceLifecycleAndSecurity() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let engineManifest = makeTestEngineManifest()
            let engineRootURL = paths.enginesDirURL.appendingPathComponent(engineManifest.engineId, isDirectory: true)
            let templatePrefixURL = engineRootURL.appendingPathComponent("template-prefix", isDirectory: true)

            // Populate Golden Template Prefix with system32 file and hostile z: -> / symlink
            let templateSystem32 = templatePrefixURL.appendingPathComponent("drive_c/windows/system32", isDirectory: true)
            let templateDosDevices = templatePrefixURL.appendingPathComponent("dosdevices", isDirectory: true)
            try fm.createDirectory(at: templateSystem32, withIntermediateDirectories: true)
            try fm.createDirectory(at: templateDosDevices, withIntermediateDirectories: true)

            let seedPayload = Data("ORIGINAL_GOLDEN_NTDLL".utf8)
            try seedPayload.write(to: templateSystem32.appendingPathComponent("ntdll.dll"))
            try fm.createSymbolicLink(
                atPath: templateDosDevices.appendingPathComponent("z:").path,
                withDestinationPath: "/"
            )
            try fm.createSymbolicLink(
                atPath: templateDosDevices.appendingPathComponent("c:").path,
                withDestinationPath: "../drive_c"
            )

            let gameInstallDir = sandboxURL.appendingPathComponent("Games/PicoParkClassic", isDirectory: true)
            try fm.createDirectory(at: gameInstallDir, withIntermediateDirectories: true)

            let service = BottleCloneService(paths: paths)

            // Measure APFS clonefile(2) bottle creation latency
            let clock = ContinuousClock()
            var createdResult: (config: BottleConfig, bottleRootURL: URL, prefixURL: URL)?
            let elapsed = try clock.measure {
                createdResult = try service.createBottle(
                    displayName: "Pico Park Bottle",
                    engine: engineManifest,
                    engineRootURL: engineRootURL,
                    windowsVersion: .win10,
                    gameDirectoryToMap: gameInstallDir
                )
            }
            let elapsedMs = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
            #expect(elapsedMs < 50.0)

            let created = try #require(createdResult)
            #expect(created.config.displayName == "Pico Park Bottle")
            #expect(created.config.clonedFromTemplateSha256 == engineManifest.provenance.archiveSha256)
            #expect(created.config.driveMappings?["g:"] == gameInstallDir.standardizedFileURL.path)

            // Verify Z:\ quarantine removed z: symlink
            let zLinkPath = created.prefixURL.appendingPathComponent("dosdevices/z:").path
            #expect((try? fm.attributesOfItem(atPath: zLinkPath)) == nil)

            // Verify C:\ points to ../drive_c and G:\ points to gameInstallDir
            let cDest = try fm.destinationOfSymbolicLink(
                atPath: created.prefixURL.appendingPathComponent("dosdevices/c:").path
            )
            #expect(cDest == "../drive_c")

            let gDest = try fm.destinationOfSymbolicLink(
                atPath: created.prefixURL.appendingPathComponent("dosdevices/g:").path
            )
            #expect(gDest == gameInstallDir.standardizedFileURL.path)

            // Verify CoW isolation: mutating bottle ntdll.dll does not alter template ntdll.dll
            let clonedNtdll = created.prefixURL.appendingPathComponent("drive_c/windows/system32/ntdll.dll")
            try Data("MUTATED_IN_BOTTLE".utf8).write(to: clonedNtdll)
            let goldenDataAfterMutation = try Data(contentsOf: templateSystem32.appendingPathComponent("ntdll.dll"))
            #expect(goldenDataAfterMutation == seedPayload)

            // Verify CRUD (list, load, save, delete)
            #expect(try service.listBottles().count == 1)
            var loaded = try service.loadBottle(id: created.config.bottleId).config
            loaded.syncPrimitive = .esync
            try service.saveBottle(loaded)
            #expect(try service.loadBottle(id: created.config.bottleId).config.syncPrimitive == .esync)

            try service.deleteBottle(id: created.config.bottleId)
            #expect(try service.listBottles().isEmpty)

            // Verify synthetic fallback when Golden Template Prefix directory does not exist on disk
            let unmaterializedEngineRoot = sandboxURL.appendingPathComponent("UnmaterializedEngine", isDirectory: true)
            let fallbackBottle = try service.createBottle(
                displayName: "Synthetic Fallback Bottle",
                engine: engineManifest,
                engineRootURL: unmaterializedEngineRoot
            )
            #expect(fm.fileExists(atPath: fallbackBottle.prefixURL.appendingPathComponent("drive_c").path))
            #expect(fm.fileExists(atPath: fallbackBottle.prefixURL.appendingPathComponent("dosdevices").path))
            #expect(fallbackBottle.config.clonedFromTemplateSha256 == nil)

            // Verify symlink escape rejection on deleteBottle
            let victimDir = sandboxURL.appendingPathComponent("ProtectedHostFolder", isDirectory: true)
            try fm.createDirectory(at: victimDir, withIntermediateDirectories: true)
            let victimMarker = victimDir.appendingPathComponent("keep.txt")
            try Data("SAFE".utf8).write(to: victimMarker)

            let rogueId = UUID()
            let rogueBottlePath = paths.bottlesDirURL.appendingPathComponent(rogueId.uuidString)
            try fm.createSymbolicLink(atPath: rogueBottlePath.path, withDestinationPath: victimDir.path)

            #expect(throws: NotOverError.self) {
                try service.deleteBottle(id: rogueId)
            }
            #expect(fm.fileExists(atPath: victimMarker.path))
        }
    }

    // MARK: - GraphicsRouter Priority & Fallback Matrix

    @Test("GraphicsRouter enforces priority matrix, engine capability fallbacks, and manual overrides")
    func graphicsRouterPriorityMatrix() {
        let router = GraphicsRouter()
        let fullEngine = makeTestEngineManifest(
            includeDxmt: true,
            includeDxvk: true,
            includeVkd3d: true,
            includeD9mt: true
        )
        let bareEngine = makeTestEngineManifest(
            includeDxmt: false,
            includeDxvk: false,
            includeVkd3d: false,
            includeD9mt: false
        )
        let d9mtOnlyEngine = makeTestEngineManifest(
            includeDxmt: false,
            includeDxvk: false,
            includeVkd3d: false,
            includeD9mt: true
        )

        func meta(_ apis: [GraphicsAPI]) -> PEMetadata {
            PEMetadata(
                machine: .x86_64,
                is64Bit: true,
                subsystem: .windowsGui,
                sectionAlignmentBytes: 4096,
                importedGraphicsApis: apis,
                detectedRuntimeTags: [.customNative]
            )
        }

        // 1. Vulkan beats D3D12 / D3D11
        let vulkanRoute = router.resolveRoute(for: meta([.d3d11, .d3d12, .vulkan]), engine: fullEngine)
        #expect(vulkanRoute.backend == .winevulkanPassthrough)
        #expect(vulkanRoute.vulkanIcd == .kosmickrisp)

        // 2. D3D12 beats D3D11, falls back to wined3dVulkan when vkd3d-proton absent
        let d3d12Route = router.resolveRoute(for: meta([.d3d11, .d3d12, .dxgi]), engine: fullEngine)
        #expect(d3d12Route.backend == .vkd3dProtonD3d12)
        #expect(d3d12Route.vulkanIcd == .kosmickrisp)
        #expect(router.resolveRoute(for: meta([.d3d12]), engine: bareEngine).backend == .wined3dVulkan)

        // 3. D3D11 / D3D10 selects 1-Hop DXMT with vulkanIcd == .none
        let d3d11Route = router.resolveRoute(for: meta([.d3d9, .d3d11, .dxgi]), engine: fullEngine)
        #expect(d3d11Route.backend == .dxmtD3d11)
        #expect(d3d11Route.vulkanIcd == .none)
        #expect(router.resolveRoute(for: meta([.d3d10]), engine: bareEngine).backend == .wined3dVulkan)

        // 4. D3D9 / D3D8 selects DXVK -> D9MT -> WineD3D
        let d3d9Dxvk = router.resolveRoute(for: meta([.d3d9]), engine: fullEngine)
        #expect(d3d9Dxvk.backend == .dxvkD3d9)
        #expect(d3d9Dxvk.vulkanIcd == .kosmickrisp)

        let d3d9D9mt = router.resolveRoute(for: meta([.d3d8]), engine: d9mtOnlyEngine)
        #expect(d3d9D9mt.backend == .d9mtD3d9)
        #expect(d3d9D9mt.vulkanIcd == .none)

        #expect(router.resolveRoute(for: meta([.d3d9]), engine: bareEngine).backend == .wined3dVulkan)

        // 5. OpenGL selects Mesa Zink + KosmicKrisp
        let glRoute = router.resolveRoute(for: meta([.opengl]), engine: fullEngine)
        #expect(glRoute.backend == .zinkOpengl)
        #expect(glRoute.vulkanIcd == .kosmickrisp)

        // 6. GDI-only selects gdiSoftware with vulkanIcd == .none
        let gdiRoute = router.resolveRoute(for: meta([.gdiOnly]), engine: fullEngine)
        #expect(gdiRoute.backend == .gdiSoftware)
        #expect(gdiRoute.vulkanIcd == .none)

        // 7. Manual override preserved verbatim
        let manual = GraphicsRoute(
            selectionMode: .manualOverride,
            backend: .d9mtD3d9,
            vulkanIcd: .none,
            metalHudEnabled: true,
            metalFxSpatialScale: 1.5
        )
        let preserved = router.resolveRoute(for: meta([.vulkan, .d3d12]), engine: fullEngine, existingRoute: manual)
        #expect(preserved == manual)
    }

    // MARK: - ShaderVaultManager & EnvironmentSynthesizer Tests

    @Test("EnvironmentSynthesizer builds clean LaunchPlan, stages x64/x32 DLLs, wires ShaderVault + SteamAppId, and blocks kernel anti-cheat")
    func environmentSynthesizerAndAntiCheatGate() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let engine = makeTestEngineManifest()
            let engineRootURL = paths.enginesDirURL.appendingPathComponent(engine.engineId, isDirectory: true)

            // Create prefix with both system32 and syswow64 to verify dual-arch DLL staging
            let prefixURL = sandboxURL.appendingPathComponent("TestPrefix", isDirectory: true)
            try fm.createDirectory(
                at: prefixURL.appendingPathComponent("drive_c/windows/system32"),
                withIntermediateDirectories: true
            )
            try fm.createDirectory(
                at: prefixURL.appendingPathComponent("drive_c/windows/syswow64"),
                withIntermediateDirectories: true
            )

            let bottle = BottleConfig(
                displayName: "Pico Park Bottle",
                engineId: engine.engineId,
                syncPrimitive: .msync,
                shaderVaultEnabled: true,
                environmentOverrides: [
                    "WINEDEBUG": "err+all",
                    "SHARED_KEY": "from_bottle"
                ]
            )

            let picoParkGame = GameProfile(
                title: "PICO PARK: Classic Edition",
                bottleId: bottle.bottleId,
                executablePath: "/Games/PicoPark/pico_park.exe",
                launchArguments: ["-windowed"],
                ladderRung: 1,
                peMetadata: PEMetadata(
                    machine: .x86_64,
                    is64Bit: true,
                    subsystem: .windowsGui,
                    sectionAlignmentBytes: 4096,
                    importedGraphicsApis: [.d3d9],
                    detectedRuntimeTags: [.customNative, .steamworks64, .xinput]
                ),
                graphicsRoute: GraphicsRoute(
                    selectionMode: .autoFromPe,
                    backend: .dxvkD3d9,
                    vulkanIcd: .kosmickrisp,
                    metalHudEnabled: true,
                    metalFxSpatialScale: 1.5
                ),
                steamIntegration: SteamIntegration(
                    mode: .appidFileOnly,
                    steamAppId: 461040
                ),
                environmentOverrides: [
                    "SHARED_KEY": "from_game"
                ]
            )

            let synthesizer = EnvironmentSynthesizer(paths: paths)
            let plan = try synthesizer.synthesizeLaunchPlan(
                game: picoParkGame,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )

            #expect(plan.steamAppIdToWrite == 461040)
            #expect(plan.arguments == ["-windowed"])
            #expect(plan.environment["WINEPREFIX"] == prefixURL.standardizedFileURL.path)
            #expect(plan.environment["WINEMSYNC"] == "1")
            #expect(plan.environment["WINEDLLOVERRIDES"] == "mscoree,mshtml=;d3d9,d3d8=n,b")
            #expect(plan.environment["VK_ICD_FILENAMES"]?.hasSuffix("graphics/icd/kosmickrisp_icd.json") == true)
            #expect(plan.environment["MTL_HUD_ENABLED"] == "1")
            #expect(plan.environment["DXMT_METALFX_SPATIAL_SWAPCHAIN"] == "1")
            #expect(plan.environment["DXMT_CONFIG"] == "d3d11.metalSpatialUpscaleFactor=1.5")
            #expect(plan.environment["SteamAppId"] == "461040")
            #expect(plan.environment["SteamGameId"] == "461040")
            #expect(plan.environment["WINEDEBUG"] == "err+all")
            #expect(plan.environment["SHARED_KEY"] == "from_game")
            #expect(plan.environment["MESA_SHADER_CACHE_DIR"]?.contains("ShaderVault/kosmickrisp/26.3.0") == true)
            #expect(plan.environment["DXVK_STATE_CACHE_PATH"]?.contains("ShaderVault/dxvk/steam-461040") == true)
            #expect(plan.environment["DXMT_SHADER_CACHE"] == "1")
            #expect(plan.environment["DXMT_SHADER_CACHE_PATH"]?.contains("ShaderVault/dxmt/steam-461040") == true)
            #expect(plan.environment["VKD3D_SHADER_CACHE_PATH"]?.contains("ShaderVault/vkd3d-proton/steam-461040") == true)

            // Verify both system32 (x64) and syswow64 (x32) DXVK DLL rules were emitted
            #expect(plan.dllStagingRules.count == 4)
            #expect(plan.dllStagingRules.contains {
                $0.destinationSubdirectory == "drive_c/windows/system32" && $0.dllFileName == "d3d9.dll"
            })
            #expect(plan.dllStagingRules.contains {
                $0.destinationSubdirectory == "drive_c/windows/syswow64" && $0.dllFileName == "d3d9.dll"
            })

            // Verify DXMT route omits VK_ICD_FILENAMES when vulkanIcd == .none
            var dxmtGame = picoParkGame
            dxmtGame.graphicsRoute = GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none)
            let dxmtPlan = try synthesizer.synthesizeLaunchPlan(
                game: dxmtGame,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(dxmtPlan.environment["VK_ICD_FILENAMES"] == nil)
            #expect(dxmtPlan.environment["WINEDLLOVERRIDES"] == "mscoree,mshtml=;d3d11,d3d10core,dxgi,winemetal=b,n")

            // Verify wine.app/Contents/MacOS/wine takes precedence as wineExecutableURL when executable
            let resolvedEngine = engine.resolvedPaths(rootDirectory: engineRootURL)
            let wineAppExec = resolvedEngine.unixLibDirURL.appendingPathComponent("wine.app/Contents/MacOS/wine")
            try fm.createDirectory(at: wineAppExec.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: wineAppExec)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wineAppExec.path)
            let appPlan = try synthesizer.synthesizeLaunchPlan(
                game: dxmtGame,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(appPlan.wineExecutableURL.path == wineAppExec.standardizedFileURL.path)
            #expect(appPlan.environment["WINELOADER"] == wineAppExec.standardizedFileURL.path)

            // Verify G:\ DOS path synthesis when bottle maps g: to the game folder
            var mappedBottle = bottle
            mappedBottle.driveMappings = ["g:": "/Games/PapersPlease"]
            var papersGame = picoParkGame
            papersGame.executablePath = "/Games/PapersPlease/PapersPlease.exe"
            papersGame.workingDirectory = "/Games/PapersPlease"
            let mappedPlan = try synthesizer.synthesizeLaunchPlan(
                game: papersGame,
                bottle: mappedBottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(mappedPlan.windowsExecutablePath == "G:\\PapersPlease.exe")

            // Verify Kernel Anti-Cheat block and explicit env override escape hatch
            var anticheatGame = picoParkGame
            anticheatGame.peMetadata.detectedRuntimeTags.append(.kernelAnticheatUnsupported)
            #expect(throws: NotOverError.self) {
                _ = try synthesizer.synthesizeLaunchPlan(
                    game: anticheatGame,
                    bottle: bottle,
                    prefixURL: prefixURL,
                    engine: engine,
                    engineRootURL: engineRootURL
                )
            }

            anticheatGame.environmentOverrides = ["NOTOVER_ALLOW_UNSUPPORTED_ANTICHEAT": "1"]
            let allowedPlan = try synthesizer.synthesizeLaunchPlan(
                game: anticheatGame,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(allowedPlan.gameId == anticheatGame.gameId)

            // Verify Chromium/CEF apps on DXMT receive --in-process-gpu and --no-sandbox without duplicates
            var cefGame = dxmtGame
            cefGame.peMetadata.detectedRuntimeTags = [.chromiumEmbedded, .customNative]
            cefGame.launchArguments = ["--lang=en-us"]
            let cefPlan = try synthesizer.synthesizeLaunchPlan(
                game: cefGame,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(cefPlan.arguments == ["--lang=en-us", "--in-process-gpu", "--no-sandbox"])

            var manualDisableGpuCef = cefGame
            manualDisableGpuCef.launchArguments = ["--disable-gpu", "--no-sandbox"]
            let manualCefPlan = try synthesizer.synthesizeLaunchPlan(
                game: manualDisableGpuCef,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(manualCefPlan.arguments == ["--disable-gpu", "--no-sandbox"])
        }
    }

    @Test("Synthesizes Proton steam.exe wrapper for .protonSteamWrapper games")
    func protonSteamWrapperSynthesis() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let engine = makeTestEngineManifest()
            let engineRootURL = paths.enginesDirURL.appendingPathComponent(engine.engineId, isDirectory: true)

            let shimDir = paths.rootURL.appendingPathComponent("SteamShim/x64", isDirectory: true)
            try FileManager.default.createDirectory(at: shimDir, withIntermediateDirectories: true)
            let steamExe = shimDir.appendingPathComponent("steam.exe")
            try Data("MZ".utf8).write(to: steamExe)

            let prefixURL = sandboxURL.appendingPathComponent("TestPrefix", isDirectory: true)
            try FileManager.default.createDirectory(
                at: prefixURL.appendingPathComponent("drive_c/Games/Genshin", isDirectory: true),
                withIntermediateDirectories: true
            )
            let gameExe = prefixURL.appendingPathComponent("drive_c/Games/Genshin/GenshinImpact.exe")
            try Data("MZ".utf8).write(to: gameExe)

            let bottle = BottleConfig(displayName: "Genshin Bottle", engineId: engine.engineId)
            var game = GameProfile(
                title: "Genshin Impact",
                bottleId: bottle.bottleId,
                executablePath: gameExe.path,
                launchArguments: ["-windowed"],
                ladderRung: 3,
                peMetadata: PEMetadata(
                    machine: .x86_64,
                    is64Bit: true,
                    subsystem: .windowsGui,
                    sectionAlignmentBytes: 4096,
                    importedGraphicsApis: [.d3d11, .dxgi],
                    detectedRuntimeTags: [.unityMono, .protonSteamWrapper]
                ),
                graphicsRoute: GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none),
                steamIntegration: SteamIntegration(mode: .none)
            )

            let synthesizer = EnvironmentSynthesizer(paths: paths)
            let wrappedPlan = try synthesizer.synthesizeLaunchPlan(
                game: game,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )

            #expect(wrappedPlan.windowsExecutablePath == "C:\\windows\\system32\\steam.exe")
            #expect(wrappedPlan.arguments == ["C:\\Games\\Genshin\\GenshinImpact.exe", "-windowed"])
            #expect(wrappedPlan.environment["SteamOS"] == "1")
            #expect(wrappedPlan.environment["SteamDeck"] == "1")
            #expect(wrappedPlan.environment["SteamTenfoot"] == "1")
            #expect(wrappedPlan.environment["SteamGameId"] == "umu-genshin")
            #expect(wrappedPlan.environment["WINE_DISABLE_VULKAN_OPWR"] == "1")
            #expect(wrappedPlan.dllStagingRules.contains {
                $0.destinationSubdirectory == "drive_c/windows/system32" && $0.dllFileName == "steam.exe"
            })

            game.environmentOverrides = ["NOTOVER_USE_STEAM_WRAPPER": "0"]
            let optOutPlan = try synthesizer.synthesizeLaunchPlan(
                game: game,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(optOutPlan.windowsExecutablePath == "C:\\Games\\Genshin\\GenshinImpact.exe")
            #expect(optOutPlan.arguments == ["-windowed"])
        }
    }

    // MARK: - GameCatalogStore CRUD Tests

    @Test("GameCatalogStore persists, lists in deterministic rung order, loads, and deletes GameProfiles")
    func gameCatalogStoreCRUD() async throws {
        try await withTemporaryAppPaths { paths, _ in
            let store = GameCatalogStore(paths: paths)
            #expect(try await store.listGames().isEmpty)

            let bottleId = UUID()
            let baseMeta = PEMetadata(
                machine: .x86_64,
                is64Bit: true,
                subsystem: .windowsGui,
                sectionAlignmentBytes: 4096,
                importedGraphicsApis: [.d3d11],
                detectedRuntimeTags: [.unityIl2cpp]
            )
            let baseRoute = GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none)

            let rung3Game = GameProfile(
                title: "Hollow Unity Title",
                bottleId: bottleId,
                executablePath: "/Games/Hollow/Hollow.exe",
                ladderRung: 3,
                peMetadata: baseMeta,
                graphicsRoute: baseRoute
            )
            let rung1Game = GameProfile(
                title: "PICO PARK: Classic Edition",
                bottleId: bottleId,
                executablePath: "/Games/Pico/pico_park.exe",
                ladderRung: 1,
                peMetadata: baseMeta,
                graphicsRoute: GraphicsRoute(backend: .dxvkD3d9, vulkanIcd: .kosmickrisp)
            )

            try await store.saveGame(rung3Game)
            try await store.saveGame(rung1Game)

            let listed = try await store.listGames()
            #expect(listed.map(\.gameId) == [rung1Game.gameId, rung3Game.gameId])

            var loaded = try await store.loadGame(id: rung1Game.gameId)
            #expect(loaded == rung1Game)

            loaded.latestBenchmark = BenchmarkRecord(
                recordedAtUtc: "2026-11-30T04:00:00Z",
                coldLaunchMs: 1120,
                steadyStateFps: 60.0,
                peakRssMb: 284.5,
                cleanShutdownVerified: true,
                status: .verifiedGold
            )
            try await store.saveGame(loaded)
            #expect(try await store.loadGame(id: rung1Game.gameId).latestBenchmark?.status == .verifiedGold)

            try await store.deleteGame(id: rung1Game.gameId)
            await #expect(throws: NotOverError.gameNotFound(gameId: rung1Game.gameId)) {
                _ = try await store.loadGame(id: rung1Game.gameId)
            }
            await #expect(throws: NotOverError.gameNotFound(gameId: rung1Game.gameId)) {
                try await store.deleteGame(id: rung1Game.gameId)
            }
        }
    }

    @Test("RegistrySynthesizer emits Retina, clamped DPI, and virtual desktop .reg patches")
    func registrySynthesizerGeneratesValidPatches() throws {
        let synth = RegistrySynthesizer()
        var bottle = BottleConfig(
            displayName: "HiDPI Bottle",
            engineId: "wine-11.21-osx64-r1",
            windowsVersion: .win11,
            displayConfig: BottleDisplayConfig(
                retinaMode: true,
                dpi: 192,
                virtualDesktop: VirtualDesktopSpec(enabled: true, width: 1920, height: 1080)
            )
        )

        let reg1 = synth.generateUserRegistryPatch(for: bottle)
        #expect(reg1.contains("\"Version\"=\"win11\""))
        #expect(reg1.contains("\"RetinaMode\"=\"Y\""))
        #expect(reg1.contains("\"LogPixels\"=dword:000000c0"))
        #expect(reg1.contains("\"Default\"=\"1920x1080\""))

        bottle.displayConfig.retinaMode = false
        bottle.displayConfig.dpi = 48 // clamped to 96 (0x60)
        bottle.displayConfig.virtualDesktop = VirtualDesktopSpec(enabled: false)
        let reg2 = synth.generateUserRegistryPatch(for: bottle)
        #expect(reg2.contains("\"RetinaMode\"=\"N\""))
        #expect(reg2.contains("\"LogPixels\"=dword:00000060"))
        #expect(reg2.contains("\"Desktop\"=-"))
        #expect(reg2.contains("[HKEY_LOCAL_MACHINE\\SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64]"))
        #expect(reg2.contains("[HKEY_LOCAL_MACHINE\\SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86]"))
        #expect(reg2.contains("\"Installed\"=dword:00000001"))
    }

    @Test("RegistrySynthesizer detects missing Wow64 VC++ runtime keys on arm64ec and prepares sync plan once")
    func syncsWow64VCRuntimeKeysWhenMissing() async throws {
        try await withTemporaryAppPaths { _, sandboxURL in
            let fm = FileManager.default
            let synth = RegistrySynthesizer()
            let prefixURL = sandboxURL.appendingPathComponent("Prefix", isDirectory: true)
            try fm.createDirectory(at: prefixURL.appendingPathComponent("drive_c/windows/system32", isDirectory: true), withIntermediateDirectories: true)

            let engineRoot = sandboxURL.appendingPathComponent("Engine", isDirectory: true)
            let engine = makeTestEngineManifest(engineId: "wine-11.23-arm64ec-fex-r1", profile: .arm64ecFex)
            let bottle = BottleConfig(displayName: "HYP", engineId: engine.engineId)

            #expect(!synth.hasWow64VCRuntimeRegistration(in: prefixURL))
            let syncPlan = try synth.prepareWow64VCRuntimeSyncLaunchPlanIfNeeded(
                for: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRoot
            )
            #expect(syncPlan != nil)
            #expect(syncPlan?.arguments.contains("C:\\windows\\temp\\notover-display.reg") == true)

            let installerDummy = sandboxURL.appendingPathComponent("setup.exe")
            try Data("MZ".utf8).write(to: installerDummy)
            var mutableBottle = bottle
            let installerPrepared = try GameInstallerService().synthesizeInstallerLaunchPlan(
                installerURL: installerDummy,
                bottle: &mutableBottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRoot
            )
            #expect(installerPrepared.plan.environment["WINEDEBUG"] == "-all,err+module,err+ntoskrnl")

            let sysReg = """
            WINE REGISTRY Version 2
            [Software\\\\Wow6432Node\\\\Microsoft\\\\VisualStudio\\\\14.0\\\\VC\\\\Runtimes\\\\x64] 1796025609
            "Installed"=dword:00000001
            """
            try sysReg.write(to: prefixURL.appendingPathComponent("system.reg"), atomically: true, encoding: .utf8)
            #expect(synth.hasWow64VCRuntimeRegistration(in: prefixURL))
            #expect(try synth.prepareWow64VCRuntimeSyncLaunchPlanIfNeeded(
                for: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRoot
            ) == nil)
            // Combined bottle registry sync still triggers until Mac Driver QoL defaults exist in user.reg.
            #expect(try synth.prepareBottleRegistrySyncLaunchPlanIfNeeded(
                for: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRoot
            ) != nil)
            let userReg = """
            WINE REGISTRY Version 2
            [Software\\\\Wine\\\\Mac Driver] 1796025609
            "AllowImmovableWindows"="N"
            "CursorClippingLocksWindows"="N"
            """
            try userReg.write(to: prefixURL.appendingPathComponent("user.reg"), atomically: true, encoding: .utf8)
            #expect(synth.hasMacDriverQoLRegistration(in: prefixURL))
            #expect(try synth.prepareBottleRegistrySyncLaunchPlanIfNeeded(
                for: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRoot
            ) == nil)
        }
    }

    @Test("DependencyVerbInstaller resolves catalog verbs, verifies SHA-256 cache, and builds LaunchPlan")
    func dependencyVerbInstallerTests() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-verb-test-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let installer = DependencyVerbInstaller(cacheDirectoryURL: tempRoot)
        let vcrun = try installer.verb(id: "vcrun2022_x64")
        #expect(vcrun.archiveFileName == "VC_redist.x64.exe")
        #expect(throws: NotOverError.self) {
            _ = try installer.verb(id: "nonexistent_verb")
        }

        // Write a deterministic dummy artifact and verify SHA-256 helper + cache reuse
        let payload = Data("NOTOVER_VERB_FIXTURE".utf8)
        let cachedURL = installer.cachedArtifactURL(for: vcrun)
        try fm.createDirectory(at: cachedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try payload.write(to: cachedURL)
        let digest = try installer.sha256Hex(of: cachedURL)
        #expect(digest.count == 64)

        let pinnedSpec = DependencyVerbSpec(
            id: "pinned_test",
            displayName: "Pinned Test",
            category: "runtime",
            archiveFileName: "VC_redist.x64.exe",
            downloadURL: URL(string: "https://example.invalid/vc_redist.x64.exe")!,
            expectedSha256: digest,
            installerArguments: ["/quiet"]
        )
        let pinnedPath = installer.cachedArtifactURL(for: pinnedSpec)
        try fm.createDirectory(at: pinnedPath.deletingLastPathComponent(), withIntermediateDirectories: true)
        try payload.write(to: pinnedPath)
        let verifiedURL = try await installer.ensureCachedArtifact(for: pinnedSpec)
        #expect(verifiedURL == pinnedPath)
    }

    @Test("EngineCatalogDownloader verifies SHA-256, extracts local engine archive, and switches bottle engine")
    func engineCatalogDownloaderTests() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-catalog-test-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = AppPaths(rootURL: tempRoot.appendingPathComponent("NotOverAppSupport"))
        try paths.ensureDirectoriesExist()

        let engineSourceDir = tempRoot.appendingPathComponent("source-engine/wine-test-r4", isDirectory: true)
        try fm.createDirectory(at: engineSourceDir, withIntermediateDirectories: true)
        let manifest = makeTestEngineManifest(engineId: "wine-test-r4")
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: engineSourceDir.appendingPathComponent("manifest.json"))

        let archiveURL = tempRoot.appendingPathComponent("wine-test-r4.tar.gz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-czf", archiveURL.path, "-C", tempRoot.appendingPathComponent("source-engine").path, "wine-test-r4"]
        try tar.run()
        tar.waitUntilExit()
        #expect(tar.terminationStatus == 0)

        let downloader = EngineCatalogDownloader(
            paths: paths,
            cacheDirURL: tempRoot.appendingPathComponent("cache")
        )
        let archiveBytes = try Data(contentsOf: archiveURL)
        let shaHex = SHA256.hash(data: archiveBytes).map { String(format: "%02x", $0) }.joined()

        let catalogIndex = EngineCatalogIndex(entries: [
            EngineCatalogEntry(
                engineId: "wine-test-r4",
                displayName: "Wine Test R4",
                version: "11.21-r4",
                translationProfile: .arm64ecFex,
                downloadURL: archiveURL,
                sha256: shaHex,
                sizeBytes: Int64(archiveBytes.count)
            )
        ])
        let catalogURL = tempRoot.appendingPathComponent("engine-catalog.json")
        try JSONEncoder().encode(catalogIndex).write(to: catalogURL)

        let entries = try await downloader.fetchCatalog(from: catalogURL)
        #expect(entries.count == 1)
        #expect(entries[0].engineId == "wine-test-r4")

        // Tampered SHA-256 must fail before extraction
        let badEntry = EngineCatalogEntry(
            engineId: "wine-test-r4",
            displayName: "Tampered",
            version: "11.21-r4",
            translationProfile: .arm64ecFex,
            downloadURL: archiveURL,
            sha256: String(repeating: "0", count: 64),
            sizeBytes: Int64(archiveBytes.count)
        )
        do {
            _ = try await downloader.installEngine(entry: badEntry)
            Issue.record("Expected SHA-256 mismatch error")
        } catch {
            // Expected
        }

        let installed = try await downloader.installEngine(entry: entries[0])
        #expect(installed.manifest.engineId == "wine-test-r4")
        #expect(fm.fileExists(atPath: paths.enginesDirURL.appendingPathComponent("wine-test-r4/manifest.json").path))

        // Create dummy bottle and switch its engineId
        let bottleService = BottleCloneService(paths: paths)
        let dummyPrefix = tempRoot.appendingPathComponent("dummy-prefix", isDirectory: true)
        try fm.createDirectory(at: dummyPrefix.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dummyPrefix.appendingPathComponent("drive_c/windows/system32"), withIntermediateDirectories: true)
        let otherManifest = makeTestEngineManifest(engineId: "wine-other-r1")
        let otherEngineRoot = paths.enginesDirURL.appendingPathComponent("wine-other-r1", isDirectory: true)
        try fm.createDirectory(at: otherEngineRoot.appendingPathComponent("template-prefix/dosdevices"), withIntermediateDirectories: true)
        try fm.createDirectory(at: otherEngineRoot.appendingPathComponent("template-prefix/drive_c/windows/system32"), withIntermediateDirectories: true)
        try JSONEncoder().encode(otherManifest).write(to: otherEngineRoot.appendingPathComponent("manifest.json"))

        let created = try bottleService.createBottle(
            displayName: "Switch Bottle",
            engine: otherManifest,
            engineRootURL: otherEngineRoot,
            gameDirectoryToMap: nil
        )
        #expect(created.config.engineId == "wine-other-r1")

        let fexDir = paths.enginesDirURL.appendingPathComponent("wine-test-r4/fex", isDirectory: true)
        try fm.createDirectory(at: fexDir, withIntermediateDirectories: true)
        try Data("xtajit64".utf8).write(to: fexDir.appendingPathComponent("xtajit64.dll"))
        try Data("xtajit".utf8).write(to: fexDir.appendingPathComponent("xtajit.dll"))
        try Data("stale-gst".utf8).write(to: created.prefixURL.appendingPathComponent("drive_c/windows/system32/winegstreamer.dll"))

        let switched = try await downloader.switchBottleEngine(bottleId: created.config.bottleId, toEngineId: "wine-test-r4")
        #expect(switched.engineId == "wine-test-r4")
        #expect(fm.fileExists(atPath: created.prefixURL.appendingPathComponent("drive_c/windows/system32/xtajit64.dll").path))
        #expect(fm.fileExists(atPath: created.prefixURL.appendingPathComponent("drive_c/windows/system32/xtajit.dll").path))
        #expect(!fm.fileExists(atPath: created.prefixURL.appendingPathComponent("drive_c/windows/system32/winegstreamer.dll").path))
    }

    // MARK: - GameInstallerService Tests

    @Test("GameInstallerService synthesizes .exe/.msi plans with Z: quarantine and ranks new executables")
    func gameInstallerPlanSnapshotAndCandidateRanking() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let engineManifest = makeTestEngineManifest()
            let engineRoot = paths.enginesDirURL.appendingPathComponent("test-engine", isDirectory: true)
            let resolved = engineManifest.resolvedPaths(rootDirectory: engineRoot)

            try fm.createDirectory(at: resolved.wineBinaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: resolved.wineBinaryURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: resolved.wineBinaryURL.path)
            try fm.createDirectory(at: resolved.goldenTemplatePrefixDirURL.appendingPathComponent("drive_c/windows/system32"), withIntermediateDirectories: true)
            try fm.createDirectory(at: resolved.goldenTemplatePrefixDirURL.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
            try Data("MZ".utf8).write(to: resolved.goldenTemplatePrefixDirURL.appendingPathComponent("drive_c/windows/explorer.exe"))

            let bottleService = BottleCloneService(paths: paths)
            let existingGameDir = sandboxURL.appendingPathComponent("ExistingExternal", isDirectory: true)
            try fm.createDirectory(at: existingGameDir, withIntermediateDirectories: true)

            var (bottle, _, prefixURL) = try bottleService.createBottle(
                displayName: "Installer Test Bottle",
                engine: engineManifest,
                engineRootURL: engineRoot,
                gameDirectoryToMap: existingGameDir
            )

            // Seed a pre-existing user executable so diff only surfaces newly installed files.
            let preExistingDir = prefixURL.appendingPathComponent("drive_c/Program Files/AlreadyHere", isDirectory: true)
            try fm.createDirectory(at: preExistingDir, withIntermediateDirectories: true)
            try Data("MZ".utf8).write(to: preExistingDir.appendingPathComponent("old_app.exe"))

            let installerDir = sandboxURL.appendingPathComponent("Downloads", isDirectory: true)
            try fm.createDirectory(at: installerDir, withIntermediateDirectories: true)
            let setupExe = installerDir.appendingPathComponent("setup_hollow_knight.exe")
            let patchMsi = installerDir.appendingPathComponent("patch.msi")
            try Data("MZ".utf8).write(to: setupExe)
            try Data("MSI".utf8).write(to: patchMsi)

            let installerService = GameInstallerService(paths: paths)
            #expect(installerService.isInnoSetupInstaller(installerURL: setupExe) == false)
            let fakeInnoExe = installerDir.appendingPathComponent("setup_inno.exe")
            try Data("MZ...Inno Setup Setup Data (5.6.2)".utf8).write(to: fakeInnoExe)
            #expect(installerService.isInnoSetupInstaller(installerURL: fakeInnoExe) == true)

            let defaultTarget = try installerService.defaultInstallTargetDirectory(prefixURL: prefixURL, title: "Factorio: Space Age")
            #expect(defaultTarget.lastPathComponent == "Factorio- Space Age")

            let before = installerService.snapshotDriveCExecutables(prefixURL: prefixURL)
            #expect(before.executables.keys.contains { $0.hasSuffix("old_app.exe") })
            #expect(!before.executables.keys.contains { $0.hasSuffix("explorer.exe") })

            let exePrepared = try installerService.synthesizeInstallerLaunchPlan(
                installerURL: setupExe,
                additionalArguments: ["/SILENT"],
                bottle: &bottle,
                prefixURL: prefixURL,
                engine: engineManifest,
                engineRootURL: engineRoot,
                bottleService: bottleService
            )
            #expect(exePrepared.mappedTemporaryInstallerDrive == true)
            #expect(exePrepared.plan.windowsExecutablePath == "I:\\setup_hollow_knight.exe")
            #expect(exePrepared.plan.arguments == ["/SILENT"])
            #expect(bottle.driveMappings?["g:"] == existingGameDir.standardizedFileURL.path)
            #expect(!fm.fileExists(atPath: prefixURL.appendingPathComponent("dosdevices/z:").path))

            let msiPrepared = try installerService.synthesizeInstallerLaunchPlan(
                installerURL: patchMsi,
                additionalArguments: ["/quiet"],
                bottle: &bottle,
                prefixURL: prefixURL,
                engine: engineManifest,
                engineRootURL: engineRoot,
                bottleService: bottleService
            )
            #expect(msiPrepared.plan.targetExecutableURL == resolved.wineBinaryURL)
            #expect(msiPrepared.plan.windowsExecutablePath == nil)
            #expect(msiPrepared.plan.arguments == ["msiexec", "/i", "I:\\patch.msi", "/quiet"])

            try installerService.cleanupTemporaryInstallerDriveMapping(
                bottle: &bottle,
                prefixURL: prefixURL,
                bottleService: bottleService
            )
            #expect(bottle.driveMappings?["i:"] == nil)
            #expect(bottle.driveMappings?["g:"] == existingGameDir.standardizedFileURL.path)
            #expect(!fm.fileExists(atPath: prefixURL.appendingPathComponent("dosdevices/i:").path))

            // Simulate installer dropping main binary + uninstaller + crash handler into drive_c
            let gameInstallDir = prefixURL.appendingPathComponent("drive_c/GOG Games/Hollow Knight", isDirectory: true)
            try fm.createDirectory(at: gameInstallDir, withIntermediateDirectories: true)
            let mainExe = gameInstallDir.appendingPathComponent("hollow_knight.exe")
            let uninsExe = gameInstallDir.appendingPathComponent("unins000.exe")
            let crashExe = gameInstallDir.appendingPathComponent("UnityCrashHandler64.exe")
            let scriptInterpExe = gameInstallDir.appendingPathComponent("scriptinterpreter.exe")
            try Data(repeating: 0x41, count: 600_000).write(to: mainExe)
            try Data("MZ".utf8).write(to: uninsExe)
            try Data("MZ".utf8).write(to: crashExe)
            try Data("MZ".utf8).write(to: scriptInterpExe)

            let candidates = installerService.diffAndRankNewExecutables(
                before: before,
                in: prefixURL,
                installerURL: setupExe,
                preferredTitle: "Hollow Knight"
            )
            #expect(candidates.count == 4)
            #expect(candidates.first?.url.lastPathComponent == "hollow_knight.exe")
            #expect(candidates.first?.isLikelyGameExecutable == true)
            #expect(candidates.first?.displayName == "Hollow Knight")
            let helpers = candidates.filter { !$0.isLikelyGameExecutable }.map(\.url.lastPathComponent)
            #expect(Set(helpers) == Set(["unins000.exe", "UnityCrashHandler64.exe", "scriptinterpreter.exe"]))
        }
    }

    @Test("NotOverRecipeService exports .notover archives, detects sidecar recipes, and blocks unsafe zip paths")
    func notOverRecipeExportImportAndSidecar() async throws {
        try await withTemporaryAppPaths { paths, tempRoot in
            let fm = FileManager.default
            let service = NotOverRecipeService(paths: paths)

            let bottleDir = tempRoot.appendingPathComponent("prefix/drive_c/Games/Factorio", isDirectory: true)
            try fm.createDirectory(at: bottleDir, withIntermediateDirectories: true)
            let exeURL = bottleDir.appendingPathComponent("factorio.exe")
            try Data("MZ".utf8).write(to: exeURL)

            let bottle = BottleConfig(
                displayName: "Factorio Bottle",
                engineId: "wine-11.21-osx64-r1",
                windowsVersion: .win10,
                syncPrimitive: .msync,
                displayConfig: BottleDisplayConfig(retinaMode: true, dpi: 192),
                installedVerbs: ["vcrun2022_x64"]
            )
            let game = GameProfile(
                title: "Factorio Space Age",
                bottleId: bottle.bottleId,
                executablePath: exeURL.path,
                workingDirectory: bottleDir.path,
                launchArguments: ["--force-opengl"],
                ladderRung: 2,
                peMetadata: PEMetadata(
                    machine: .x86_64,
                    is64Bit: true,
                    subsystem: .windowsGui,
                    sectionAlignmentBytes: 4096,
                    importedGraphicsApis: [.opengl],
                    detectedRuntimeTags: [.customNative]
                ),
                graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
            )

            let recipe = service.synthesizeRecipe(
                from: game,
                bottle: bottle,
                acquisitionKind: .bundledFiles,
                supervisedChildProcessHints: ["helper.exe"],
                notes: "Uses OpenGL backend."
            )
            #expect(recipe.acquisition.postInstallExecutableRelativePath == "Games/Factorio/factorio.exe")
            #expect(recipe.bottleTemplate.displayConfig.dpi == 192)
            #expect(recipe.launchConfig.launchArguments == ["--force-opengl"])

            // 1. Export full .notover archive (renamed zip) + inspect + extract
            let archiveURL = tempRoot.appendingPathComponent("Factorio.notover")
            let sampleIconData = Data([0x89, 0x50, 0x4E, 0x47])
            try service.exportNotOverArchive(
                recipe: recipe,
                iconPNGData: sampleIconData,
                payloadSourceURL: bottleDir,
                to: archiveURL
            )
            #expect(fm.fileExists(atPath: archiveURL.path))

            let inspected = try service.inspectImportedFile(at: archiveURL)
            #expect(inspected.isArchive == true)
            #expect(inspected.recipe.title == "Factorio Space Age")
            #expect(inspected.extractedIconData == sampleIconData)
            #expect(inspected.hasBundledPayload == true)
            #expect(inspected.payloadEntries.contains("payload/factorio.exe"))

            let extractDest = tempRoot.appendingPathComponent("extracted_game", isDirectory: true)
            try service.extractPayload(from: archiveURL, into: extractDest)
            #expect(fm.fileExists(atPath: extractDest.appendingPathComponent("factorio.exe").path))

            // 2. Sidecar JSON detection next to .exe
            let sidecarURL = service.sidecarURL(nextTo: exeURL)
            try service.exportRecipeJSON(recipe, to: sidecarURL)
            let detected = service.detectSidecarRecipe(near: exeURL)
            #expect(detected?.title == "Factorio Space Age")
            #expect(detected?.launchConfig.launchArguments == ["--force-opengl"])

            // 3. Reject zip containing Zip-Slip traversal entry
            let evilStaging = tempRoot.appendingPathComponent("evil_zip_stage", isDirectory: true)
            try fm.createDirectory(at: evilStaging, withIntermediateDirectories: true)
            try service.exportRecipeJSON(recipe, to: evilStaging.appendingPathComponent("notover-recipe.json"))
            let evilArchive = tempRoot.appendingPathComponent("evil.notover")
            let pythonZip = Process()
            pythonZip.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            pythonZip.arguments = [
                "-c",
                "import zipfile, sys; z = zipfile.ZipFile(sys.argv[1], 'w'); z.writestr('notover-recipe.json', open(sys.argv[2]).read()); z.writestr('payload/../escape.txt', 'x'); z.close()",
                evilArchive.path,
                evilStaging.appendingPathComponent("notover-recipe.json").path
            ]
            try pythonZip.run()
            pythonZip.waitUntilExit()
            #expect(throws: NotOverError.self) {
                _ = try service.inspectImportedFile(at: evilArchive)
            }

            // 4. Multi-part installer bundling (.exe + -1.bin + -2.bin) and log/Downloads discovery
            let dlDir = tempRoot.appendingPathComponent("Downloads", isDirectory: true)
            let installerSubdir = dlDir.appendingPathComponent("factorio_77293", isDirectory: true)
            try fm.createDirectory(at: installerSubdir, withIntermediateDirectories: true)
            let setupMain = installerSubdir.appendingPathComponent("setup_factorio_space_age.exe")
            let bin1 = installerSubdir.appendingPathComponent("setup_factorio_space_age-1.bin")
            let bin2 = installerSubdir.appendingPathComponent("setup_factorio_space_age-2.bin")
            let unrelatedOther = installerSubdir.appendingPathComponent("setup_factorio_base.exe")
            try Data("MZ".utf8).write(to: setupMain)
            try Data(repeating: 0x11, count: 64).write(to: bin1)
            try Data(repeating: 0x22, count: 32).write(to: bin2)
            try Data("MZ".utf8).write(to: unrelatedOther)

            let companions = NotOverRecipeService.installerCompanionFiles(for: setupMain)
            #expect(companions.map(\.lastPathComponent) == [
                "setup_factorio_space_age.exe",
                "setup_factorio_space_age-1.bin",
                "setup_factorio_space_age-2.bin"
            ])

            let installerArchive = tempRoot.appendingPathComponent("FactorioInstaller.notover")
            let installerRecipe = service.synthesizeRecipe(
                from: game,
                bottle: bottle,
                acquisitionKind: .installerRequired,
                installerFileName: setupMain.lastPathComponent,
                preferInnoextract: true
            )
            try service.exportNotOverArchive(
                recipe: installerRecipe,
                iconPNGData: nil,
                payloadSourceURLs: companions,
                to: installerArchive
            )
            let inspectedInstaller = try service.inspectImportedFile(at: installerArchive)
            #expect(inspectedInstaller.payloadEntries.contains("payload/setup_factorio_space_age.exe"))
            #expect(inspectedInstaller.payloadEntries.contains("payload/setup_factorio_space_age-1.bin"))
            #expect(inspectedInstaller.payloadEntries.contains("payload/setup_factorio_space_age-2.bin"))
            #expect(!inspectedInstaller.payloadEntries.contains("payload/setup_factorio_base.exe"))

            let matchedInDownloads = service.discoverInstallerSource(
                for: bottle,
                gameTitle: "Factorio Space Age",
                downloadsDirURL: dlDir
            )
            #expect(matchedInDownloads?.installerFileName == "setup_factorio_space_age.exe")
        }
    }

    @Test("EngineCatalogDownloader installs bundled .tar.gz engine on first launch and skips when already present")
    func installBundledEnginesIfNeeded() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let bundledDir = sandboxURL.appendingPathComponent("BundledEngines", isDirectory: true)
            let stagingRoot = sandboxURL.appendingPathComponent("EngineStage", isDirectory: true)
            let engineDir = stagingRoot.appendingPathComponent("wine-test-r1", isDirectory: true)
            try fm.createDirectory(at: bundledDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: engineDir.appendingPathComponent("wine/bin", isDirectory: true), withIntermediateDirectories: true)

            let manifest = makeTestEngineManifest()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let manifestData = try encoder.encode(manifest)
            try manifestData.write(to: engineDir.appendingPathComponent("manifest.json"))

            let archiveURL = bundledDir.appendingPathComponent("wine-test-r1.tar.gz")
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-czf", archiveURL.path, "-C", stagingRoot.path, "wine-test-r1"]
            try tar.run()
            tar.waitUntilExit()
            #expect(tar.terminationStatus == 0)

            let downloader = EngineCatalogDownloader(paths: paths)
            let installed = try await downloader.installBundledEnginesIfNeeded(from: bundledDir)
            #expect(installed.count == 1)
            #expect(installed.first?.manifest.engineId == manifest.engineId)

            let discovered = try await EngineRegistryActor(paths: paths).discoverEngines()
            #expect(discovered.count == 1)

            // Subsequent call with existing engine should return existing without re-extracting
            let second = try await downloader.installBundledEnginesIfNeeded(from: bundledDir)
            #expect(second.count == 1)
        }
    }

    @Test("EngineCatalogDownloader upgrades existing bundled engine when companion manifest digest changes and preserves template-prefix")
    func installBundledEngineUpgradesOnDigestMismatch() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let bundledDir = sandboxURL.appendingPathComponent("BundledEngines", isDirectory: true)
            let stagingRoot = sandboxURL.appendingPathComponent("EngineStage", isDirectory: true)
            let engineDir = stagingRoot.appendingPathComponent("wine-test-r1", isDirectory: true)
            try fm.createDirectory(at: bundledDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: engineDir.appendingPathComponent("wine/bin", isDirectory: true), withIntermediateDirectories: true)

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

            // Install v1 into user's Engines directory along with a warm template-prefix marker
            let v1Manifest = makeTestEngineManifest(engineId: "wine-test-r1")
            let installedDir = paths.enginesDirURL.appendingPathComponent("wine-test-r1", isDirectory: true)
            let templateMarker = installedDir.appendingPathComponent("template-prefix/drive_c/marker.txt")
            try fm.createDirectory(at: installedDir.appendingPathComponent("wine/bin", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: templateMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("warm-prefix".utf8).write(to: templateMarker)
            try encoder.encode(v1Manifest).write(to: installedDir.appendingPathComponent("manifest.json"))

            // Bundle v2 with a different archiveSha256 (and no template-prefix in the archive)
            var v2Manifest = v1Manifest
            v2Manifest.provenance.archiveSha256 = String(repeating: "c", count: 64)
            let v2ManifestData = try encoder.encode(v2Manifest)
            try v2ManifestData.write(to: engineDir.appendingPathComponent("manifest.json"))
            try v2ManifestData.write(to: bundledDir.appendingPathComponent("wine-test-r1.manifest.json"))
            try Data("v2-binary".utf8).write(to: engineDir.appendingPathComponent("wine/bin/wine"))

            let archiveURL = bundledDir.appendingPathComponent("wine-test-r1.tar.gz")
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-czf", archiveURL.path, "-C", stagingRoot.path, "wine-test-r1"]
            try tar.run()
            tar.waitUntilExit()
            #expect(tar.terminationStatus == 0)

            let downloader = EngineCatalogDownloader(paths: paths)
            let updated = try await downloader.installBundledEnginesIfNeeded(from: bundledDir)
            #expect(updated.count == 1)
            #expect(updated.first?.manifest.provenance.archiveSha256 == String(repeating: "c", count: 64))
            #expect(fm.fileExists(atPath: templateMarker.path))
            #expect(try String(contentsOf: installedDir.appendingPathComponent("wine/bin/wine"), encoding: .utf8) == "v2-binary")
        }
    }

    @Test("NotOverRecipeService matches recipe-only .notover executables inside existing bottle drive_c")
    func matchRecipeExecutableInsideExistingBottle() async throws {
        try await withTemporaryAppPaths { paths, _ in
            let fm = FileManager.default
            let bottle = BottleConfig(displayName: "HoYoPlay Bottle", engineId: "wine-11.21-osx64-r1")
            let targetExe = paths.bottlesDirURL
                .appendingPathComponent(bottle.bottleId.uuidString, isDirectory: true)
                .appendingPathComponent("prefix/drive_c/Program Files/HoYoPlay/games/Genshin Impact game/GenshinImpact.exe")
            try fm.createDirectory(at: targetExe.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("MZ".utf8).write(to: targetExe)

            let service = NotOverRecipeService(paths: paths)
            let recipe = NotOverRecipe(
                title: "Genshin Impact",
                acquisition: RecipeAcquisitionSpec(
                    kind: .externalExecutable,
                    relativeExecutablePath: "GenshinImpact.exe",
                    postInstallExecutableRelativePath: "Program Files/HoYoPlay/games/Genshin Impact game/GenshinImpact.exe"
                ),
                bottleTemplate: RecipeBottleTemplate(),
                launchConfig: RecipeLaunchConfig(graphicsRoute: GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none))
            )

            let match = service.findMatchingExecutableInExistingBottles(for: recipe, bottles: [bottle])
            #expect(match?.bottle.bottleId == bottle.bottleId)
            #expect(match?.executableURL == targetExe.standardizedFileURL)
            #expect(match?.relativeToDriveC == "Program Files/HoYoPlay/games/Genshin Impact game/GenshinImpact.exe")

            // Path traversal outside drive_c must be rejected cleanly
            let unsafeRecipe = NotOverRecipe(
                title: "Escape Test",
                acquisition: RecipeAcquisitionSpec(
                    kind: .externalExecutable,
                    relativeExecutablePath: "../../../../etc/passwd",
                    postInstallExecutableRelativePath: "../../../Windows/evil.exe"
                ),
                bottleTemplate: RecipeBottleTemplate(),
                launchConfig: RecipeLaunchConfig(graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none))
            )
            #expect(service.findMatchingExecutableInExistingBottles(for: unsafeRecipe, bottles: [bottle]) == nil)
        }
    }

    @Test("BottleCloneService preserves existing E: SSD mapping when exe resides inside mounted folder")
    func preservesExistingMountedDriveMapping() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let ssdRoot = sandboxURL.appendingPathComponent("PortableSSD", isDirectory: true)
            let gameDir = ssdRoot.appendingPathComponent("Genshin Impact game", isDirectory: true)
            try fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
            let exeURL = gameDir.appendingPathComponent("GenshinImpact.exe")
            try Data("MZ".utf8).write(to: exeURL)

            let prefixURL = sandboxURL.appendingPathComponent("Bottle/prefix", isDirectory: true)
            try fm.createDirectory(at: prefixURL.appendingPathComponent("drive_c", isDirectory: true), withIntermediateDirectories: true)

            let service = BottleCloneService(paths: paths)
            var bottle = BottleConfig(
                displayName: "HoYoPlay",
                engineId: "wine-11.21-osx64-r1",
                driveMappings: ["e:": ssdRoot.standardizedFileURL.path]
            )

            let mappedNewG = try service.ensureExecutableDirectoryMappedIfNeeded(
                for: exeURL,
                bottle: &bottle,
                prefixURL: prefixURL,
                externalVolumes: []
            )
            #expect(!mappedNewG)
            #expect(bottle.driveMappings?["g:"] == nil)
            #expect(EnvironmentSynthesizer.resolveWindowsDosPath(
                for: exeURL,
                prefixURL: prefixURL,
                driveMappings: bottle.driveMappings
            ) == "E:\\Genshin Impact game\\GenshinImpact.exe")

            // Auto-syncing external volumes exposes new volumes without overwriting existing drives or touching Z:
            let secondSSD = sandboxURL.appendingPathComponent("SecondSSD", isDirectory: true)
            try fm.createDirectory(at: secondSSD, withIntermediateDirectories: true)
            let synced = try service.syncExternalVolumesIfNeeded(
                bottle: &bottle,
                prefixURL: prefixURL,
                externalVolumes: [ssdRoot, secondSSD]
            )
            #expect(synced)
            #expect(bottle.driveMappings?["e:"] == ssdRoot.standardizedFileURL.path)
            #expect(bottle.driveMappings?["f:"] == secondSSD.standardizedFileURL.path)
            #expect(bottle.driveMappings?["z:"] == nil)
        }
    }

    @Test("GameInstallerService auto-orders base, DLC, and patch setups and gathers multi-setup .bin companions")
    func multiSetupAutoOrderingAndPackaging() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let setupsDir = sandboxURL.appendingPathComponent("Setups", isDirectory: true)
            try fm.createDirectory(at: setupsDir, withIntermediateDirectories: true)

            let spaceAgeExe = setupsDir.appendingPathComponent("setup_factorio_space_age_2.0.11_(77293).exe")
            let spaceAgeBin1 = setupsDir.appendingPathComponent("setup_factorio_space_age_2.0.11_(77293)-1.bin")
            let spaceAgeBin2 = setupsDir.appendingPathComponent("setup_factorio_space_age_2.0.11_(77293)-2.bin")
            let baseExe = setupsDir.appendingPathComponent("setup_factorio_2.0.11_(77293).exe")
            let patchExe = setupsDir.appendingPathComponent("setup_factorio_patch_2.0.12_(78000).exe")
            let unrelatedExe = setupsDir.appendingPathComponent("setup_other_game_1.0.exe")

            for url in [spaceAgeExe, spaceAgeBin1, spaceAgeBin2, baseExe, patchExe, unrelatedExe] {
                try Data("MZ-dummy".utf8).write(to: url)
            }

            // Selecting out-of-order setups deterministically sorts Base -> Space Age Expansion -> Patch.
            let ordered = GameInstallerService.orderInstallerSequence([patchExe, spaceAgeExe, baseExe], preferredTitle: "Factorio - Space Age")
            #expect(ordered.map(\.lastPathComponent) == [
                "setup_factorio_2.0.11_(77293).exe",
                "setup_factorio_space_age_2.0.11_(77293).exe",
                "setup_factorio_patch_2.0.12_(78000).exe"
            ])

            // Sibling discovery from Space Age installer finds base + expansion + patch without unrelated games or .bin files.
            let discovered = GameInstallerService.discoverSiblingInstallers(for: spaceAgeExe)
            #expect(discovered.map(\.lastPathComponent) == [
                "setup_factorio_2.0.11_(77293).exe",
                "setup_factorio_space_age_2.0.11_(77293).exe",
                "setup_factorio_patch_2.0.12_(78000).exe"
            ])

            // Companion file collector bundles all setups plus Space Age's -1.bin and -2.bin chunks without duplicates.
            let companions = NotOverRecipeService.installerCompanionFiles(forMany: [baseExe, spaceAgeExe])
            #expect(companions.map(\.lastPathComponent) == [
                "setup_factorio_2.0.11_(77293).exe",
                "setup_factorio_space_age_2.0.11_(77293).exe",
                "setup_factorio_space_age_2.0.11_(77293)-1.bin",
                "setup_factorio_space_age_2.0.11_(77293)-2.bin"
            ])

            // Multi-step .notover export + inspect round-trip preserves ordered installerSteps and bundled payload entries.
            let service = NotOverRecipeService(paths: paths)
            let multiRecipe = NotOverRecipe(
                title: "Factorio - Space Age",
                acquisition: RecipeAcquisitionSpec(
                    kind: .installerRequired,
                    postInstallExecutableRelativePath: "Games/Factorio - Space Age/bin/x64/factorio.exe",
                    installerSteps: [
                        RecipeInstallerStep(fileName: baseExe.lastPathComponent, preferInnoextract: true),
                        RecipeInstallerStep(fileName: spaceAgeExe.lastPathComponent, preferInnoextract: true)
                    ]
                ),
                bottleTemplate: RecipeBottleTemplate(preferredEngineId: "wine-11.23-arm64ec-fex-r1"),
                launchConfig: RecipeLaunchConfig(graphicsRoute: GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none))
            )
            let archiveURL = sandboxURL.appendingPathComponent("factorio-spaceage.notover")
            try service.exportNotOverArchive(
                recipe: multiRecipe,
                iconPNGData: nil,
                payloadSourceURLs: companions,
                to: archiveURL
            )

            let inspected = try service.inspectImportedFile(at: archiveURL)
            #expect(inspected.hasBundledPayload)
            #expect(inspected.recipe.acquisition.resolvedInstallerSteps.count == 2)
            #expect(inspected.payloadEntries.contains("payload/setup_factorio_2.0.11_(77293).exe"))
            #expect(inspected.payloadEntries.contains("payload/setup_factorio_space_age_2.0.11_(77293)-1.bin"))
            #expect(inspected.payloadEntries.contains("payload/setup_factorio_space_age_2.0.11_(77293)-2.bin"))
        }
    }

    @Test("All tool and installer LaunchPlans prefer wine.app loader when executable")
    func allLaunchPlansPreferEntitledWineAppLoader() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let engine = makeTestEngineManifest()
            let engineRootURL = paths.enginesDirURL.appendingPathComponent(engine.engineId, isDirectory: true)
            let resolved = engine.resolvedPaths(rootDirectory: engineRootURL)

            #expect(resolved.preferredWineLoaderURL == resolved.wineBinaryURL)

            let appBinary = resolved.unixLibDirURL
                .appendingPathComponent("wine.app/Contents/MacOS/wine", isDirectory: false)
            try FileManager.default.createDirectory(
                at: appBinary.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data("#!/bin/sh\n".utf8).write(to: appBinary)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: appBinary.path)

            #expect(resolved.preferredWineLoaderURL == appBinary)

            let prefixURL = sandboxURL.appendingPathComponent("LoaderPrefix", isDirectory: true)
            try FileManager.default.createDirectory(
                at: prefixURL.appendingPathComponent("drive_c", isDirectory: true),
                withIntermediateDirectories: true
            )
            var bottle = BottleConfig(displayName: "Loader Test", engineId: engine.engineId)

            let regPlan = RegistrySynthesizer().synthesizeApplyLaunchPlan(
                for: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(regPlan.wineExecutableURL == appBinary)
            #expect(regPlan.targetExecutableURL == appBinary)
            #expect(regPlan.environment["WINELOADER"] == appBinary.path)

            let verbInstaller = DependencyVerbInstaller(cacheDirectoryURL: sandboxURL)
            let verbSpec = try verbInstaller.verb(id: "vcrun2022_x64")
            let dummyVerb = sandboxURL.appendingPathComponent("vc_redist.x64.exe")
            try Data("MZ".utf8).write(to: dummyVerb)
            let verbPlan = verbInstaller.synthesizeVerbLaunchPlan(
                spec: verbSpec,
                artifactURL: dummyVerb,
                bottle: bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(verbPlan.wineExecutableURL == appBinary)
            #expect(verbPlan.environment["WINELOADER"] == appBinary.path)

            let dummyMsi = sandboxURL.appendingPathComponent("setup.msi")
            try Data("MSI".utf8).write(to: dummyMsi)
            let msiPrepared = try GameInstallerService().synthesizeInstallerLaunchPlan(
                installerURL: dummyMsi,
                bottle: &bottle,
                prefixURL: prefixURL,
                engine: engine,
                engineRootURL: engineRootURL
            )
            #expect(msiPrepared.plan.wineExecutableURL == appBinary)
            #expect(msiPrepared.plan.targetExecutableURL == appBinary)
            #expect(msiPrepared.plan.environment["WINELOADER"] == appBinary.path)
        }
    }

    @Test("BottleCloneService infers Unreal/nested game roots and upgrades narrow g: mappings")
    func infersUnrealAndNestedGameRootsForGDrive() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let ueRoot = sandboxURL.appendingPathComponent("LibrarianGame", isDirectory: true)
            let engineDir = ueRoot.appendingPathComponent("Engine/Extras/Redist/en-us", isDirectory: true)
            let projectDir = ueRoot.appendingPathComponent("Librarian", isDirectory: true)
            let binDir = projectDir.appendingPathComponent("Binaries/Win64", isDirectory: true)
            try fm.createDirectory(at: engineDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: projectDir.appendingPathComponent("Librarian.uproject"))
            let shippingExe = binDir.appendingPathComponent("Librarian-Win64-Shipping.exe")
            try Data("MZ".utf8).write(to: shippingExe)

            #expect(BottleCloneService.inferGameRootDirectory(for: shippingExe).standardizedFileURL == ueRoot.standardizedFileURL)

            // Narrow g: pointing only to Binaries/Win64 is upgraded to ueRoot so ../../Librarian.uproject resolves.
            let prefixURL = sandboxURL.appendingPathComponent("Bottle/prefix", isDirectory: true)
            try fm.createDirectory(at: prefixURL.appendingPathComponent("drive_c", isDirectory: true), withIntermediateDirectories: true)
            let service = BottleCloneService(paths: paths)
            var bottle = BottleConfig(
                displayName: "Librarian",
                engineId: "wine-11.23-arm64ec-fex-r1",
                driveMappings: ["g:": binDir.standardizedFileURL.path]
            )
            let upgraded = try service.ensureExecutableDirectoryMappedIfNeeded(
                for: shippingExe,
                bottle: &bottle,
                prefixURL: prefixURL,
                externalVolumes: []
            )
            #expect(upgraded)
            #expect(bottle.driveMappings?["g:"] == ueRoot.standardizedFileURL.path)
            #expect(EnvironmentSynthesizer.resolveWindowsDosPath(
                for: shippingExe,
                prefixURL: prefixURL,
                driveMappings: bottle.driveMappings
            ) == "G:\\Librarian\\Binaries\\Win64\\Librarian-Win64-Shipping.exe")

            // Single-directory standalone executables remain mapped to their immediate parent.
            let flatDir = sandboxURL.appendingPathComponent("FlatGame", isDirectory: true)
            try fm.createDirectory(at: flatDir, withIntermediateDirectories: true)
            let flatExe = flatDir.appendingPathComponent("Game.exe")
            try Data("MZ".utf8).write(to: flatExe)
            #expect(BottleCloneService.inferGameRootDirectory(for: flatExe).standardizedFileURL == flatDir.standardizedFileURL)
        }
    }

    @Test("GameInstallerService selects game binary over prereqs/crash reporters and detects Steam depot files in bottle")
    func selectsSteamDepotPrimaryExeAndDiscoversInBottle() async throws {
        try await withTemporaryAppPaths { paths, sandboxURL in
            let fm = FileManager.default
            let prefixURL = sandboxURL.appendingPathComponent("Bottle/prefix", isDirectory: true)
            let depotDir = prefixURL.appendingPathComponent("drive_c/Games/steam-999999", isDirectory: true)
            let redistDir = depotDir.appendingPathComponent("Engine/Extras/Redist/en-us", isDirectory: true)
            let crashDir = depotDir.appendingPathComponent("Engine/Binaries/Win64", isDirectory: true)
            let gameBinDir = depotDir.appendingPathComponent("Librarian/Binaries/Win64", isDirectory: true)

            for dir in [redistDir, crashDir, gameBinDir] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }

            let prereqExe = redistDir.appendingPathComponent("UEPrereqSetup_x64.exe")
            let crashExe = crashDir.appendingPathComponent("CrashReportClient.exe")
            let gameExe = gameBinDir.appendingPathComponent("Librarian-Win64-Shipping.exe")
            try Data("MZ".utf8).write(to: prereqExe)
            try Data("MZ".utf8).write(to: crashExe)
            try Data(repeating: 0x4D, count: 600_000).write(to: gameExe)

            let service = GameInstallerService(paths: paths)
            let selected = service.selectPrimaryExecutable(
                from: [crashExe, prereqExe, gameExe],
                relativeTo: depotDir,
                preferredTitle: "Librarian"
            )
            #expect(selected?.standardizedFileURL == gameExe.standardizedFileURL)

            let discovered = service.discoverAllUserExecutables(in: prefixURL, preferredTitle: "Librarian")
            #expect(discovered.first?.url.standardizedFileURL == gameExe.standardizedFileURL)
            #expect(discovered.first(where: { $0.url.standardizedFileURL == prereqExe.standardizedFileURL })?.isLikelyGameExecutable == false)
            #expect(discovered.first(where: { $0.url.standardizedFileURL == crashExe.standardizedFileURL })?.isLikelyGameExecutable == false)
        }
    }

    @Test("RegistrySynthesizer and EnvironmentSynthesizer emit per-bottle QoL mouse, multi-monitor, FPS, and SDR settings")
    func synthesizesQoLRegistryAndEnvironmentSettings() throws {
        let bottleId = UUID()
        var bottle = BottleConfig(
            bottleId: bottleId,
            displayName: "QoL Test Bottle",
            engineId: "wine-11.23-arm64ec-fex-r1",
            qolConfig: BottleQoLConfig(
                mouseSensitivity: 0.45,
                mouseSensitivityCapturedOnly: true,
                disableMouseAcceleration: true,
                allowWindowDraggingAcrossMonitors: true,
                preventFloatingWhenInactive: true,
                displayMonitorPreference: .followLaunchMonitor,
                captureDisplaysForFullscreen: true,
                allowVerticalSync: false,
                preferredMaxFps: 60,
                forceSdr: true,
                macKeyboardShortcuts: true,
                keepDisplayAwake: true
            )
        )

        let reg = RegistrySynthesizer().generateUserRegistryPatch(for: bottle)
        #expect(reg.contains("\"MouseSensitivityScale\"=\"0.45\""))
        #expect(reg.contains("\"MouseSensitivityCapturedOnly\"=\"Y\""))
        #expect(reg.contains("\"MouseSpeed\"=\"0\""))
        #expect(reg.contains("\"MouseThreshold1\"=\"0\""))
        #expect(reg.contains("\"AllowImmovableWindows\"=\"N\""))
        #expect(reg.contains("\"CursorClippingLocksWindows\"=\"N\""))
        #expect(reg.contains("\"WindowsFloatWhenInactive\"=\"none\""))
        #expect(reg.contains("\"CaptureDisplaysForFullscreen\"=\"Y\""))
        #expect(reg.contains("\"AllowVerticalSync\"=\"N\""))
        #expect(reg.contains("\"LeftCommandIsCtrl\"=\"Y\""))
        #expect(reg.contains("\"LeftOptionIsAlt\"=\"Y\""))

        let engine = makeTestEngineManifest(engineId: bottle.engineId, profile: .arm64ecFex)
        let game = GameProfile(
            title: "Genshin Impact",
            bottleId: bottleId,
            executablePath: "C:\\Program Files\\HoYoPlay\\games\\Genshin Impact game\\GenshinImpact.exe",
            peMetadata: PEMetadata(
                machine: .x86_64,
                is64Bit: true,
                subsystem: .windowsGui,
                sectionAlignmentBytes: 4096,
                importedGraphicsApis: [.d3d11, .dxgi],
                detectedRuntimeTags: [.unityIl2cpp]
            ),
            graphicsRoute: GraphicsRoute(
                selectionMode: .manualOverride,
                backend: .dxmtD3d11,
                vulkanIcd: .none,
                metalHudEnabled: true,
                metalFxSpatialScale: 1.5
            )
        )

        let tempPaths = AppPaths(rootURL: FileManager.default.temporaryDirectory.appendingPathComponent("notover-qol-test-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: tempPaths.rootURL) }
        let synth = EnvironmentSynthesizer(paths: tempPaths)
        let prefixURL = tempPaths.rootURL.appendingPathComponent("prefix", isDirectory: true)
        let engineRoot = tempPaths.rootURL.appendingPathComponent("engine", isDirectory: true)

        let planFollow = try synth.synthesizeLaunchPlan(
            game: game,
            bottle: bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRoot,
            preferredDisplayId: 69733248
        )
        #expect(planFollow.environment["NOTOVER_MOUSE_SENSITIVITY"] == "0.45")
        #expect(planFollow.environment["NOTOVER_MOUSE_SENSITIVITY_CAPTURED_ONLY"] == "1")
        #expect(planFollow.environment["NOTOVER_PRIMARY_DISPLAY_ID"] == "69733248")
        #expect(planFollow.environment["NOTOVER_KEEP_DISPLAY_AWAKE"] == "1")
        #expect(planFollow.environment["MTL_HUD_ENABLED"] == "1")
        let dxmtCfg = planFollow.environment["DXMT_CONFIG"] ?? ""
        #expect(dxmtCfg.contains("d3d11.metalSpatialUpscaleFactor=1.5"))
        #expect(dxmtCfg.contains("d3d11.preferredMaxFrameRate=60"))
        #expect(dxmtCfg.contains("dxgi.forceSDR=True"))

        // Specific monitor override takes precedence over follow-window display ID,
        // and macosPrimary omits NOTOVER_PRIMARY_DISPLAY_ID.
        bottle.qolConfig.displayMonitorPreference = .specific
        bottle.qolConfig.preferredDisplayId = 12345678
        let planSpecific = try synth.synthesizeLaunchPlan(
            game: game,
            bottle: bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRoot,
            preferredDisplayId: 69733248
        )
        #expect(planSpecific.environment["NOTOVER_PRIMARY_DISPLAY_ID"] == "12345678")

        bottle.qolConfig.displayMonitorPreference = .macosPrimary
        let planPrimary = try synth.synthesizeLaunchPlan(
            game: game,
            bottle: bottle,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRoot,
            preferredDisplayId: 69733248
        )
        #expect(planPrimary.environment["NOTOVER_PRIMARY_DISPLAY_ID"] == nil)
    }
}
