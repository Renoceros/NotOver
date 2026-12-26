import Foundation
import Testing
@testable import NotOverModels
@testable import NotOverBridges

@Suite("NotOverBridges Steam VDF & Discovery Suite")
struct SteamBridgesTests {
    @Test("SteamVDFParser parses nested libraryfolders.vdf and serializes round-trip")
    func parseAndSerializeVdf() throws {
        let sampleVdf = """
        "libraryfolders"
        {
        \t"0"
        \t{
        \t\t"path"\t\t"/Users/tester/Library/Application Support/Steam"
        \t\t"label"\t\t""
        \t\t"apps"
        \t\t{
        \t\t\t"461040"\t\t"31457280"
        \t\t}
        \t}
        }
        """

        let parser = SteamVDFParser()
        let parsed = try parser.parse(sampleVdf)
        let zeroEntry = parsed["libraryfolders"]?[caseInsensitive: "0"]
        #expect(zeroEntry?[caseInsensitive: "path"]?.stringValue == "/Users/tester/Library/Application Support/Steam")
        #expect(zeroEntry?[caseInsensitive: "apps"]?[caseInsensitive: "461040"]?.stringValue == "31457280")

        let serialized = parser.serialize(parsed)
        let reparsed = try parser.parse(serialized)
        #expect(reparsed == parsed)
    }

    @Test("SteamIntegrationService discovers installed apps and writes compatibilitytools.d manifests")
    func discoverAppsAndRegisterCompatTool() throws {
        let fm = FileManager.default
        let tempSteam = fm.temporaryDirectory.appendingPathComponent("mock-steam-\(UUID().uuidString)")
        let steamapps = tempSteam.appendingPathComponent("steamapps")
        let picoDir = steamapps.appendingPathComponent("common/PICO PARK Classic Edition")
        try fm.createDirectory(at: picoDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempSteam) }

        let libVdf = """
        "libraryfolders"
        {
            "0"
            {
                "path" "\(tempSteam.path)"
            }
        }
        """
        try libVdf.write(to: steamapps.appendingPathComponent("libraryfolders.vdf"), atomically: true, encoding: .utf8)

        let acf = """
        "AppState"
        {
            "appid" "461040"
            "name" "PICO PARK:Classic Edition"
            "installdir" "PICO PARK Classic Edition"
            "SizeOnDisk" "28500000"
        }
        """
        try acf.write(to: steamapps.appendingPathComponent("appmanifest_461040.acf"), atomically: true, encoding: .utf8)
        try Data("MZ".utf8).write(to: picoDir.appendingPathComponent("pico_park.exe"))

        let service = SteamIntegrationService(steamRootURL: tempSteam)
        let apps = try service.discoverInstalledApps()
        #expect(apps.count == 1)
        #expect(apps.first?.appId == 461040)
        #expect(apps.first?.windowsExecutables.first?.lastPathComponent == "pico_park.exe")

        let compatDir = try service.registerCompatibilityTool(
            notoverExecutableURL: URL(fileURLWithPath: "/usr/local/bin/notover")
        )
        #expect(fm.fileExists(atPath: compatDir.appendingPathComponent("compatibilitytool.vdf").path))
        #expect(fm.fileExists(atPath: compatDir.appendingPathComponent("toolmanifest.vdf").path))
    }

    @Test("AppTrampolineExporter creates valid executable .app bundle with Info.plist, icon, and detached launch")
    func exportAppTrampolineBundle() throws {
        let fm = FileManager.default
        let tempOut = fm.temporaryDirectory.appendingPathComponent("notover-trampoline-\(UUID().uuidString)")
        try fm.createDirectory(at: tempOut, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempOut) }

        let game = GameProfile(
            title: "Papers, Please: Test",
            bottleId: UUID(),
            executablePath: "/Games/PapersPlease.exe",
            peMetadata: PEMetadata(
                machine: .x86_64,
                is64Bit: true,
                subsystem: .windowsGui,
                sectionAlignmentBytes: 4096,
                importedGraphicsApis: [.d3d11],
                detectedRuntimeTags: [.unityIl2cpp]
            ),
            graphicsRoute: GraphicsRoute(backend: .dxmtD3d11, vulkanIcd: .none)
        )

        // Minimal 1x1 RGBA PNG payload for icon conversion verification.
        let oneByOnePNG = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
            0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
            0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
            0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99,
            0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
            0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82
        ])

        let bundleURL = try AppTrampolineExporter().exportTrampoline(
            for: game,
            notoverCLIURL: URL(fileURLWithPath: "/usr/local/bin/notover"),
            destinationDirectoryURL: tempOut,
            bundleFileName: "Factorio - Space Age.app",
            iconPNGData: oneByOnePNG
        )

        #expect(bundleURL.lastPathComponent == "Factorio - Space Age.app")

        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        let launchURL = bundleURL.appendingPathComponent("Contents/MacOS/launch")
        let iconURL = bundleURL.appendingPathComponent("Contents/Resources/AppIcon.icns")
        #expect(fm.fileExists(atPath: plistURL.path))
        #expect(fm.isExecutableFile(atPath: launchURL.path))
        #expect(fm.fileExists(atPath: iconURL.path))

        let launchText = try String(contentsOf: launchURL, encoding: .utf8)
        #expect(launchText.contains(game.gameId.uuidString))
        #expect(launchText.contains("'/usr/local/bin/notover' run"))
        #expect(launchText.contains("/usr/bin/nohup"))

        let plistText = try String(contentsOf: plistURL, encoding: .utf8)
        #expect(plistText.contains("<key>CFBundleIconFile</key>"))
        #expect(plistText.contains("<string>AppIcon</string>"))
        #expect(plistText.contains("dev.notover.game.factorio-space-age"))

        #expect(AppTrampolineExporter.fallbackUserExportDirectoryURL().lastPathComponent == "Games")
        let exporter = AppTrampolineExporter()
        let found = exporter.findExportedTrampolines(for: game.gameId, searchDirectories: [tempOut])
        #expect(found.map(\.lastPathComponent) == ["Factorio - Space Age.app"])
        let removed = try exporter.removeExportedTrampolines(
            for: game.gameId,
            searchDirectories: [tempOut],
            moveToTrash: false
        )
        #expect(removed.map(\.lastPathComponent) == ["Factorio - Space Age.app"])
        #expect(!fm.fileExists(atPath: bundleURL.path))
    }

    @Test("SteamShimBridge serves session and ping responses over AF_UNIX IPC")
    func steamShimBridgeIpcRoundTrip() throws {
        let sockURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("notover-shim-test-\(UUID().uuidString.prefix(8)).sock")
        let bridge = SteamShimBridge(socketURL: sockURL, steamId64: 76561198012345678, activeAppId: 239030)
        try bridge.start()
        defer { bridge.stop() }

        let pingResp = bridge.handle(request: SteamShimRequest(command: "ping"))
        #expect(pingResp.ok == true)
        #expect(pingResp.message == "pong")
        #expect(pingResp.appId == 239030)

        let sessionResp = bridge.handle(request: SteamShimRequest(command: "get_session", appId: 728880))
        #expect(sessionResp.ok == true)
        #expect(sessionResp.appId == 728880)
        #expect(sessionResp.steamId64 == 76561198012345678)
    }
}
