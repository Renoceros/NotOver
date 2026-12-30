import Foundation
import Testing
@testable import NotOverModels

@Suite("JSON Schema Contract Round-Trip Suite")
struct ContractRoundTripTests {
    @Test("EngineManifest encodes and decodes with exact schema keys")
    func engineManifestRoundTrip() throws {
        let manifest = EngineManifest(
            engineId: "wine-11.21-arm64ec-fex-2611-r1",
            displayName: "NotOver Wine 11.21 ARM64EC + FEX-darwin + KosmicKrisp",
            version: "11.21.0",
            buildDateUtc: "2026-11-30T03:00:00Z",
            translationProfile: .arm64ecFex,
            provenance: EngineProvenance(
                fossOnlyVerified: true,
                builderRecipeCommit: "fc4cbd499f66869",
                archiveSha256: String(repeating: "a", count: 64),
                sourceReleaseUrl: "https://github.com/NotOver/Engines/releases/tag/r1"
            ),
            components: EngineComponents(
                wine: ComponentDescriptor(
                    name: "wine",
                    version: "11.21",
                    spdxLicense: .lgpl2_1OrLater,
                    upstreamRepo: "https://gitlab.winehq.org/wine/wine",
                    commitOrTag: "wine-11.21",
                    peArch: .arm64ec
                ),
                cpuTranslator: ComponentDescriptor(
                    name: "FEX-darwin",
                    version: "2611.1",
                    spdxLicense: .mit,
                    upstreamRepo: "https://github.com/dbc-hbin/FEX-darwin",
                    commitOrTag: "v0.1.1",
                    peArch: .arm64ec
                ),
                vulkanDriver: ComponentDescriptor(
                    name: "KosmicKrisp",
                    version: "26.3.0",
                    spdxLicense: .mit,
                    upstreamRepo: "https://gitlab.freedesktop.org/mesa/mesa",
                    commitOrTag: "20261128",
                    peArch: .machoArm64
                ),
                graphicsTranslators: GraphicsTranslatorsSpec(
                    dxmt: ComponentDescriptor(
                        name: "DXMT",
                        version: "0.80",
                        spdxLicense: .mit,
                        upstreamRepo: "https://github.com/3Shain/dxmt",
                        commitOrTag: "v0.80",
                        peArch: .arm64ec
                    ),
                    dxvk: ComponentDescriptor(
                        name: "DXVK",
                        version: "3.2",
                        spdxLicense: .zlib,
                        upstreamRepo: "https://github.com/doitsujin/dxvk",
                        commitOrTag: "v3.2",
                        peArch: .arm64ec
                    )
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
                dxmtDllDir: "graphics/dxmt",
                dxvkDllDir: "graphics/dxvk",
                goldenTemplatePrefixDir: "template-prefix"
            ),
            requiredEntitlements: [.allowJit, .allowUnsignedExecutableMemory, .disableLibraryValidation]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(manifest)
        let decoded = try JSONDecoder().decode(EngineManifest.self, from: data)
        #expect(decoded == manifest)

        let resolved = decoded.resolvedPaths(rootDirectory: URL(fileURLWithPath: "/tmp/Engines/test-engine"))
        #expect(resolved.wineBinaryURL.path == "/tmp/Engines/test-engine/wine/bin/wine")
        #expect(resolved.goldenTemplatePrefixDirURL.path == "/tmp/Engines/test-engine/template-prefix")
    }

    @Test("BottleConfig and GameProfile encode strictly within schema keys")
    func bottleAndGameProfileRoundTrip() throws {
        let bottleId = UUID()
        let bottle = BottleConfig(
            bottleId: bottleId,
            displayName: "Pico Park Classic Bottle",
            engineId: "wine-11.21-arm64ec-fex-2611-r1",
            windowsVersion: .win10,
            syncPrimitive: .msync
        )

        let game = GameProfile(
            title: "PICO PARK: Classic Edition",
            bottleId: bottleId,
            executablePath: "/Games/PicoParkClassic/pico_park.exe",
            ladderRung: 1,
            peMetadata: PEMetadata(
                machine: .x86_64,
                is64Bit: true,
                subsystem: .windowsGui,
                sectionAlignmentBytes: 4096,
                importedGraphicsApis: [.d3d9],
                detectedRuntimeTags: [.steamworks64, .xinput]
            ),
            graphicsRoute: GraphicsRoute(
                selectionMode: .autoFromPe,
                backend: .dxvkD3d9,
                vulkanIcd: .kosmickrisp
            ),
            steamIntegration: SteamIntegration(
                mode: .appidFileOnly,
                steamAppId: 461040
            )
        )

        let bottleData = try JSONEncoder().encode(bottle)
        let gameData = try JSONEncoder().encode(game)

        #expect(try JSONDecoder().decode(BottleConfig.self, from: bottleData) == bottle)
        #expect(try JSONDecoder().decode(GameProfile.self, from: gameData) == game)

        // Legacy bottle.json without `qolConfig` still decodes cleanly with QoL defaults.
        let legacyBottleJSON = """
        {
          "bottleId": "\(bottleId.uuidString)",
          "createdAtUtc": "2026-12-01T00:00:00Z",
          "displayConfig": { "dpi": 192, "retinaMode": true, "virtualDesktop": { "enabled": false } },
          "displayName": "Legacy Bottle",
          "engineId": "wine-11.23-arm64ec-fex-r1",
          "environmentOverrides": {},
          "installedVerbs": [],
          "schemaVersion": "1.0.0",
          "shaderVaultEnabled": true,
          "syncPrimitive": "msync",
          "updatedAtUtc": "2026-12-01T00:00:00Z",
          "windowsVersion": "win10"
        }
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(BottleConfig.self, from: legacyBottleJSON)
        #expect(decodedLegacy.qolConfig.mouseSensitivity == 1.0)
        #expect(decodedLegacy.qolConfig.allowWindowDraggingAcrossMonitors == true)
        #expect(decodedLegacy.qolConfig.displayMonitorPreference == .followLaunchMonitor)

        // Ensure no unexpected top-level keys violate additionalProperties: false
        let rawGameObject = try #require(JSONSerialization.jsonObject(with: gameData) as? [String: Any])
        let allowedKeys: Set<String> = [
            "schemaVersion", "gameId", "title", "bottleId", "executablePath",
            "workingDirectory", "customIconPath", "launchArguments", "ladderRung", "peMetadata",
            "graphicsRoute", "steamIntegration", "environmentOverrides", "latestBenchmark"
        ]
        #expect(Set(rawGameObject.keys).isSubset(of: allowedKeys))
    }

    @Test("NotOverRecipe encodes and decodes across all acquisition modes")
    func notOverRecipeRoundTrip() throws {
        let recipe = NotOverRecipe(
            title: "HoYoPlay",
            ladderRung: 1,
            acquisition: RecipeAcquisitionSpec(
                kind: .installerRequired,
                relativeExecutablePath: "launcher.exe",
                relativeWorkingDirectory: ".",
                postInstallExecutableRelativePath: "Program Files/HoYoPlay/launcher.exe",
                installerFileName: "HoYoPlay_install_ua.exe",
                installerArguments: ["/S"],
                preferInnoextract: false,
                downloadHintUrl: "https://hoyoplay.hoyoverse.com"
            ),
            bottleTemplate: RecipeBottleTemplate(
                windowsVersion: .win10,
                syncPrimitive: .msync,
                shaderVaultEnabled: true,
                preferredEngineId: "wine-11.21-osx64-r1",
                displayConfig: BottleDisplayConfig(retinaMode: true, dpi: 192),
                requiredVerbs: ["vcrun2022_x64"]
            ),
            launchConfig: RecipeLaunchConfig(
                graphicsRoute: GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none),
                launchArguments: ["--in-process-gpu", "--no-sandbox"],
                runtimeTags: [.chromiumEmbedded, .customNative],
                importedGraphicsApis: [.d3d11, .dxgi],
                supervisedChildProcessHints: ["HYP.exe", "HYSafeMode.exe"]
            ),
            iconFileName: "icon.png",
            notes: "Run installer, then select launcher.exe."
        )

        let data = try JSONEncoder().encode(recipe)
        let decoded = try JSONDecoder().decode(NotOverRecipe.self, from: data)
        #expect(decoded == recipe)
        #expect(decoded.acquisition.resolvedInstallerSteps.count == 1)
        #expect(decoded.acquisition.resolvedInstallerSteps.first?.fileName == "HoYoPlay_install_ua.exe")

        let multiStepSpec = RecipeAcquisitionSpec(
            kind: .installerRequired,
            postInstallExecutableRelativePath: "Games/Factorio - Space Age/bin/x64/factorio.exe",
            installerSteps: [
                RecipeInstallerStep(fileName: "setup_factorio_2.0.11_(77293).exe", preferInnoextract: true),
                RecipeInstallerStep(fileName: "setup_factorio_space_age_2.0.11_(77293).exe", preferInnoextract: true)
            ]
        )
        let multiRecipe = NotOverRecipe(
            title: "Factorio - Space Age",
            acquisition: multiStepSpec,
            bottleTemplate: RecipeBottleTemplate(),
            launchConfig: RecipeLaunchConfig(graphicsRoute: GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none))
        )
        let multiData = try JSONEncoder().encode(multiRecipe)
        let multiDecoded = try JSONDecoder().decode(NotOverRecipe.self, from: multiData)
        #expect(multiDecoded == multiRecipe)
        #expect(multiDecoded.acquisition.resolvedInstallerSteps.map(\.fileName) == [
            "setup_factorio_2.0.11_(77293).exe",
            "setup_factorio_space_age_2.0.11_(77293).exe"
        ])
        #expect(multiDecoded.acquisition.installerFileName == "setup_factorio_2.0.11_(77293).exe")
    }
}
