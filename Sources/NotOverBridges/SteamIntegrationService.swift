import Foundation
import NotOverModels

public struct InstalledSteamApp: Sendable, Equatable, Identifiable {
    public let appId: Int
    public let name: String
    public let installDirectoryURL: URL
    public let sizeOnDiskBytes: Int64
    public let windowsExecutables: [URL]

    public var id: Int { appId }

    public init(
        appId: Int,
        name: String,
        installDirectoryURL: URL,
        sizeOnDiskBytes: Int64,
        windowsExecutables: [URL]
    ) {
        self.appId = appId
        self.name = name
        self.installDirectoryURL = installDirectoryURL
        self.sizeOnDiskBytes = sizeOnDiskBytes
        self.windowsExecutables = windowsExecutables
    }
}

public struct SteamIntegrationService: Sendable {
    public let steamRootURL: URL
    private let parser = SteamVDFParser()

    public static func defaultSteamRootURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Steam")
    }

    public init(steamRootURL: URL = SteamIntegrationService.defaultSteamRootURL()) {
        self.steamRootURL = steamRootURL
    }

    public func discoverLibraryFolders() throws -> [URL] {
        let vdfURL = steamRootURL.appendingPathComponent("steamapps/libraryfolders.vdf")
        guard FileManager.default.fileExists(atPath: vdfURL.path) else {
            return []
        }

        let content = try String(contentsOf: vdfURL, encoding: .utf8)
        let root = try parser.parse(content)
        guard let foldersNode = root.first(where: { $0.key.lowercased() == "libraryfolders" })?.value.objectValue else {
            return []
        }

        var result: [URL] = []
        for key in foldersNode.keys.sorted() {
            if let entryObj = foldersNode[key]?.objectValue,
               let pathStr = entryObj["path"]?.stringValue {
                result.append(URL(fileURLWithPath: pathStr).standardizedFileURL)
            } else if let directPath = foldersNode[key]?.stringValue, directPath.hasPrefix("/") {
                result.append(URL(fileURLWithPath: directPath).standardizedFileURL)
            }
        }
        return result
    }

    public func discoverInstalledApps() throws -> [InstalledSteamApp] {
        let libraries = try discoverLibraryFolders()
        let fm = FileManager.default
        var apps: [InstalledSteamApp] = []

        for libURL in libraries {
            let steamappsURL = libURL.appendingPathComponent("steamapps")
            guard let items = try? fm.contentsOfDirectory(at: steamappsURL, includingPropertiesForKeys: nil) else {
                continue
            }

            for item in items where item.lastPathComponent.hasPrefix("appmanifest_") && item.pathExtension == "acf" {
                guard let text = try? String(contentsOf: item, encoding: .utf8),
                      let parsed = try? parser.parse(text),
                      let state = parsed.first(where: { $0.key.lowercased() == "appstate" })?.value else {
                    continue
                }

                guard let appIdStr = state[caseInsensitive: "appid"]?.stringValue,
                      let appId = Int(appIdStr),
                      let name = state[caseInsensitive: "name"]?.stringValue,
                      let installDirName = state[caseInsensitive: "installdir"]?.stringValue else {
                    continue
                }

                let sizeBytes = Int64(state[caseInsensitive: "SizeOnDisk"]?.stringValue ?? "0") ?? 0
                let installURL = steamappsURL.appendingPathComponent("common").appendingPathComponent(installDirName)
                let exes = scanWindowsExecutables(in: installURL)

                apps.append(
                    InstalledSteamApp(
                        appId: appId,
                        name: name,
                        installDirectoryURL: installURL,
                        sizeOnDiskBytes: sizeBytes,
                        windowsExecutables: exes
                    )
                )
            }
        }

        return apps.sorted { $0.appId < $1.appId }
    }

    public func registerCompatibilityTool(notoverExecutableURL: URL) throws -> URL {
        let compatDir = steamRootURL
            .appendingPathComponent("compatibilitytools.d")
            .appendingPathComponent("NotOver")
        try FileManager.default.createDirectory(at: compatDir, withIntermediateDirectories: true)

        let compatToolVdf: [String: VDFValue] = [
            "compatibilitytools": .object([
                "compat_tools": .object([
                    "NotOver": .object([
                        "install_path": .string("."),
                        "display_name": .string("NotOver (Zero-VM FOSS Engine)"),
                        "from_oslist": .string("windows"),
                        "to_oslist": .string("macos")
                    ])
                ])
            ])
        ]

        let toolManifestVdf: [String: VDFValue] = [
            "manifest": .object([
                "version": .string("2"),
                "commandline": .string("\"\(notoverExecutableURL.path)\" steam-launch %verb%"),
                "commandline_waitforexitandrun": .string("\"\(notoverExecutableURL.path)\" steam-launch waitforexitandrun")
            ])
        ]

        try parser.serialize(compatToolVdf).write(
            to: compatDir.appendingPathComponent("compatibilitytool.vdf"),
            atomically: true,
            encoding: .utf8
        )
        try parser.serialize(toolManifestVdf).write(
            to: compatDir.appendingPathComponent("toolmanifest.vdf"),
            atomically: true,
            encoding: .utf8
        )

        return compatDir
    }

    private func scanWindowsExecutables(in directoryURL: URL) -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directoryURL.path),
              let enumerator = fm.enumerator(
                  at: directoryURL,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles, .skipsPackageDescendants]
              ) else {
            return []
        }

        var exes: [URL] = []
        var visited = 0
        for case let fileURL as URL in enumerator {
            visited += 1
            if visited > 400 { break }
            if fileURL.pathExtension.lowercased() == "exe" {
                exes.append(fileURL)
            }
        }
        return exes.sorted { $0.path < $1.path }
    }
}
