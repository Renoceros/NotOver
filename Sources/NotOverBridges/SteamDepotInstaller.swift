import Foundation
import NotOverModels
import NotOverRuntime

public enum SteamDepotAuthMode: Sendable, Equatable {
    case qrCode
    case usernameCached(String)
    case anonymous
}

public struct SteamDepotInstaller: Sendable {
    public static let defaultToolURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/NotOver/Tools/DepotDownloader/DepotDownloader")
    }()

    public static let releaseDownloadURL = URL(
        string: "https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_3.4.0/DepotDownloader-macos-arm64.zip"
    )!

    public let toolExecutableURL: URL

    public init(toolExecutableURL: URL = SteamDepotInstaller.defaultToolURL) {
        self.toolExecutableURL = toolExecutableURL
    }

    public func isToolInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: toolExecutableURL.path)
    }

    public func ensureToolInstalled(logBuffer: LogRingBuffer? = nil) async throws -> URL {
        if isToolInstalled() {
            return toolExecutableURL
        }

        let toolDir = toolExecutableURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: toolDir, withIntermediateDirectories: true)
        let zipURL = toolDir.appendingPathComponent("DepotDownloader-macos-arm64.zip")

        await logBuffer?.append(
            source: .supervisor,
            line: "[STEAM-DEPOT] Downloading open-source DepotDownloader (macos-arm64, GPL-2.0)..."
        )

        let (downloadedTempURL, _) = try await URLSession.shared.download(from: Self.releaseDownloadURL)
        if FileManager.default.fileExists(atPath: zipURL.path) {
            try FileManager.default.removeItem(at: zipURL)
        }
        try FileManager.default.moveItem(at: downloadedTempURL, to: zipURL)

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-qo", zipURL.path, "-d", toolDir.path]
        try unzip.run()
        unzip.waitUntilExit()

        guard unzip.terminationStatus == 0,
              FileManager.default.fileExists(atPath: toolExecutableURL.path) else {
            throw NotOverError.configurationInvalid(reason: "Failed to extract DepotDownloader archive")
        }

        _ = removexattr(toolExecutableURL.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: toolExecutableURL.path)
        return toolExecutableURL
    }

    public func downloadWindowsDepot(
        appId: Int,
        destinationDirectoryURL: URL,
        authMode: SteamDepotAuthMode,
        logBuffer: LogRingBuffer
    ) async throws -> [URL] {
        let binaryURL = try await ensureToolInstalled(logBuffer: logBuffer)
        try FileManager.default.createDirectory(at: destinationDirectoryURL, withIntermediateDirectories: true)

        var args: [String] = [
            "-app", String(appId),
            "-os", "windows",
            "-dir", destinationDirectoryURL.path
        ]

        switch authMode {
        case .qrCode:
            args.append(contentsOf: ["-qr", "-remember-password"])
        case .usernameCached(let username):
            args.append(contentsOf: ["-username", username, "-remember-password"])
        case .anonymous:
            break
        }

        let plan = LaunchPlan(
            gameId: UUID(),
            title: "DepotDownloader App \(appId)",
            bottleId: UUID(),
            engineId: "host-depotdownloader",
            translationProfile: .arm64ecFex,
            prefixURL: destinationDirectoryURL,
            wineExecutableURL: binaryURL,
            wineserverExecutableURL: destinationDirectoryURL.appendingPathComponent(".none"),
            targetExecutableURL: binaryURL,
            workingDirectoryURL: destinationDirectoryURL,
            arguments: args,
            environment: [
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"
            ],
            graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
        )

        let supervisor = WineProcessSupervisor()
        let summary = try await supervisor.execute(plan: plan, logBuffer: logBuffer, reaperGraceSeconds: 0.2)
        guard summary.exitCode == 0 else {
            throw NotOverError.configurationInvalid(
                reason: "DepotDownloader exited with status \(summary.exitCode) for Steam AppID \(appId)"
            )
        }

        return findExecutables(in: destinationDirectoryURL)
    }

    private func findExecutables(in directoryURL: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var found: [URL] = []
        for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "exe" {
            found.append(fileURL)
        }
        return found.sorted { $0.path < $1.path }
    }
}
