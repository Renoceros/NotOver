import Foundation
import NotOverModels

public struct RegistrySynthesizer: Sendable {
    public init() {}

    public func generateUserRegistryPatch(for config: BottleConfig) -> String {
        let clampedDpi = max(96, min(384, config.displayConfig.dpi))
        let dpiHex = String(format: "%08x", clampedDpi)
        let retinaValue = config.displayConfig.retinaMode ? "Y" : "N"

        var lines: [String] = [
            "Windows Registry Editor Version 5.00",
            "",
            "[HKEY_CURRENT_USER\\Software\\Wine]",
            "\"Version\"=\"\(config.windowsVersion.rawValue)\"",
            "",
            "[HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]",
            "\"RetinaMode\"=\"\(retinaValue)\"",
            "\"AllowVerticalSync\"=\"Y\"",
            "",
            "[HKEY_CURRENT_USER\\Control Panel\\Desktop]",
            "\"LogPixels\"=dword:\(dpiHex)",
            ""
        ]

        let vd = config.displayConfig.virtualDesktop
        if vd.enabled, let width = vd.width, let height = vd.height, width >= 640, height >= 480 {
            lines.append(contentsOf: [
                "[HKEY_CURRENT_USER\\Software\\Wine\\Explorer]",
                "\"Desktop\"=\"Default\"",
                "",
                "[HKEY_CURRENT_USER\\Software\\Wine\\Explorer\\Desktops]",
                "\"Default\"=\"\(width)x\(height)\"",
                ""
            ])
        } else {
            lines.append(contentsOf: [
                "[HKEY_CURRENT_USER\\Software\\Wine\\Explorer]",
                "\"Desktop\"=-",
                ""
            ])
        }

        return lines.joined(separator: "\r\n")
    }

    public func writeRegistryPatchFile(for config: BottleConfig, inside prefixURL: URL) throws -> URL {
        let tempDir = prefixURL
            .appendingPathComponent("drive_c", isDirectory: true)
            .appendingPathComponent("windows", isDirectory: true)
            .appendingPathComponent("temp", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let regURL = tempDir.appendingPathComponent("notover-display.reg", isDirectory: false)
        let content = generateUserRegistryPatch(for: config)
        try content.write(to: regURL, atomically: true, encoding: .utf8)
        return regURL
    }

    public func synthesizeApplyLaunchPlan(
        for config: BottleConfig,
        prefixURL: URL,
        engine: EngineManifest,
        engineRootURL: URL,
        title: String = "Regedit Apply"
    ) -> LaunchPlan {
        let resolved = engine.resolvedPaths(rootDirectory: engineRootURL)
        let loaderURL = resolved.preferredWineLoaderURL
        let standardizedPrefixURL = prefixURL.standardizedFileURL
        return LaunchPlan(
            gameId: UUID(),
            title: title,
            bottleId: config.bottleId,
            engineId: engine.engineId,
            translationProfile: engine.translationProfile,
            prefixURL: standardizedPrefixURL,
            wineExecutableURL: loaderURL,
            wineserverExecutableURL: resolved.wineserverBinaryURL,
            targetExecutableURL: loaderURL,
            windowsExecutablePath: nil,
            workingDirectoryURL: standardizedPrefixURL,
            arguments: ["regedit", "/S", "C:\\windows\\temp\\notover-display.reg"],
            environment: resolved.baseRuntimeEnvironment(
                prefixURL: standardizedPrefixURL,
                syncPrimitive: config.syncPrimitive
            ),
            graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
        )
    }
}
