import Foundation
import Testing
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
}
