import Foundation
import NotOverModels

public struct RegistrySynthesizer: Sendable {
    public init() {}

    public func generateUserRegistryPatch(for config: BottleConfig) -> String {
        let clampedDpi = max(96, min(384, config.displayConfig.dpi))
        let dpiHex = String(format: "%08x", clampedDpi)
        let retinaValue = config.displayConfig.retinaMode ? "Y" : "N"
        let qol = config.qolConfig
        let vsyncValue = qol.allowVerticalSync ? "Y" : "N"
        let captureFullscreenValue = qol.captureDisplaysForFullscreen ? "Y" : "N"
        let movableValue = qol.allowWindowDraggingAcrossMonitors ? "N" : "Y"
        let macModifierValue = qol.macKeyboardShortcuts ? "Y" : "N"
        let sensScaleStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), qol.clampedMouseSensitivity)
        let sensCapturedValue = qol.mouseSensitivityCapturedOnly ? "Y" : "N"
        let winMouseSensitivity = max(1, min(20, Int((qol.clampedMouseSensitivity * 10.0).rounded())))

        var lines: [String] = [
            "Windows Registry Editor Version 5.00",
            "",
            "[HKEY_CURRENT_USER\\Software\\Wine]",
            "\"Version\"=\"\(config.windowsVersion.rawValue)\"",
            "",
            "[HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]",
            "\"RetinaMode\"=\"\(retinaValue)\"",
            "\"AllowVerticalSync\"=\"\(vsyncValue)\"",
            "\"CaptureDisplaysForFullscreen\"=\"\(captureFullscreenValue)\"",
            "\"AllowImmovableWindows\"=\"\(movableValue)\"",
            "\"CursorClippingLocksWindows\"=\"\(movableValue)\"",
            "\"LeftCommandIsCtrl\"=\"\(macModifierValue)\"",
            "\"RightCommandIsCtrl\"=\"\(macModifierValue)\"",
            "\"LeftOptionIsAlt\"=\"\(macModifierValue)\"",
            "\"RightOptionIsAlt\"=\"\(macModifierValue)\"",
            "\"MouseSensitivityScale\"=\"\(sensScaleStr)\"",
            "\"MouseSensitivityCapturedOnly\"=\"\(sensCapturedValue)\""
        ]

        if qol.preventFloatingWhenInactive {
            lines.append("\"WindowsFloatWhenInactive\"=\"none\"")
        } else {
            lines.append("\"WindowsFloatWhenInactive\"=-")
        }

        if qol.displayMonitorPreference == .specific, let displayId = qol.preferredDisplayId, displayId > 0 {
            lines.append("\"PreferredDisplayID\"=\"\(displayId)\"")
        } else {
            lines.append("\"PreferredDisplayID\"=-")
        }

        lines.append(contentsOf: [
            "",
            "[HKEY_CURRENT_USER\\Control Panel\\Desktop]",
            "\"LogPixels\"=dword:\(dpiHex)",
            "",
            "[HKEY_CURRENT_USER\\Control Panel\\Mouse]",
            "\"MouseSensitivity\"=\"\(winMouseSensitivity)\""
        ])

        if qol.disableMouseAcceleration {
            lines.append(contentsOf: [
                "\"MouseSpeed\"=\"0\"",
                "\"MouseThreshold1\"=\"0\"",
                "\"MouseThreshold2\"=\"0\"",
                ""
            ])
        } else {
            lines.append(contentsOf: [
                "\"MouseSpeed\"=\"1\"",
                "\"MouseThreshold1\"=\"6\"",
                "\"MouseThreshold2\"=\"10\"",
                ""
            ])
        }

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

        lines.append(contentsOf: [
            // Mirror Wine's built-in VC++ 2015-2022 runtime registration into Wow6432Node so
            // highmem ARM64EC bottles (where 32-bit wow64 wineboot setup skips Wow64Install) do
            // not re-invoke 32-bit vc_redist.x64.exe bootstrappers (e.g. HoYoPlay at 100%).
            "[HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64]",
            "\"Bld\"=dword:00008d97",
            "\"Installed\"=dword:00000001",
            "\"Major\"=dword:0000000e",
            "\"Minor\"=dword:00000033",
            "\"Rbld\"=dword:00000000",
            "\"Version\"=\"14.51.36247.00\"",
            "",
            "[HKEY_LOCAL_MACHINE\\SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64]",
            "\"Bld\"=dword:00008d97",
            "\"Installed\"=dword:00000001",
            "\"Major\"=dword:0000000e",
            "\"Minor\"=dword:00000033",
            "\"Rbld\"=dword:00000000",
            "\"Version\"=\"14.51.36247.00\"",
            "",
            "[HKEY_LOCAL_MACHINE\\SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86]",
            "\"Bld\"=dword:00008d97",
            "\"Installed\"=dword:00000001",
            "\"Major\"=dword:0000000e",
            "\"Minor\"=dword:00000033",
            "\"Rbld\"=dword:00000000",
            "\"Version\"=\"14.51.36247.00\"",
            ""
        ])

        return lines.joined(separator: "\r\n")
    }

    /// Returns `true` when `system.reg` inside `prefixURL` already contains an active
    /// `Wow6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x64` (`Installed = 1`) entry.
    public func hasWow64VCRuntimeRegistration(in prefixURL: URL) -> Bool {
        let sysRegURL = prefixURL.standardizedFileURL.appendingPathComponent("system.reg", isDirectory: false)
        guard let content = try? String(contentsOf: sysRegURL, encoding: .utf8) else {
            return false
        }
        let header = "[Software\\\\Wow6432Node\\\\Microsoft\\\\VisualStudio\\\\14.0\\\\VC\\\\Runtimes\\\\x64]"
        guard let range = content.range(of: header) else {
            return false
        }
        let tail = content[range.upperBound...]
        let sectionEnd = tail.range(of: "\n[")?.lowerBound ?? tail.endIndex
        let section = tail[..<sectionEnd]
        return section.contains("\"Installed\"=dword:00000001")
    }

    /// Returns `true` when `user.reg` inside `prefixURL` has NotOver's Mac Driver QoL defaults synced
    /// (specifically `AllowImmovableWindows` / `CursorClippingLocksWindows` for multi-monitor dragging).
    public func hasMacDriverQoLRegistration(in prefixURL: URL) -> Bool {
        let userRegURL = prefixURL.standardizedFileURL.appendingPathComponent("user.reg", isDirectory: false)
        guard let content = try? String(contentsOf: userRegURL, encoding: .utf8) else {
            return false
        }
        return content.contains("\"AllowImmovableWindows\"=")
            && content.contains("\"CursorClippingLocksWindows\"=")
    }

    /// Writes `notover-display.reg` and returns a `regedit /S` LaunchPlan when the bottle is an
    /// ARM64EC/FEX prefix missing the `Wow6432Node` VC++ runtime registration.
    public func prepareWow64VCRuntimeSyncLaunchPlanIfNeeded(
        for config: BottleConfig,
        prefixURL: URL,
        engine: EngineManifest,
        engineRootURL: URL
    ) throws -> LaunchPlan? {
        guard engine.translationProfile == .arm64ecFex,
              !hasWow64VCRuntimeRegistration(in: prefixURL) else {
            return nil
        }
        _ = try writeRegistryPatchFile(for: config, inside: prefixURL)
        return synthesizeApplyLaunchPlan(
            for: config,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRootURL,
            title: "Sync Wow64 VC++ Runtime Keys"
        )
    }

    /// Writes `notover-display.reg` and returns a `regedit /S` LaunchPlan when the bottle needs
    /// either its ARM64EC `Wow6432Node` VC++ runtime registration or Mac Driver QoL defaults synced.
    public func prepareBottleRegistrySyncLaunchPlanIfNeeded(
        for config: BottleConfig,
        prefixURL: URL,
        engine: EngineManifest,
        engineRootURL: URL
    ) throws -> LaunchPlan? {
        let needsWow64Vc = engine.translationProfile == .arm64ecFex
            && !hasWow64VCRuntimeRegistration(in: prefixURL)
        let needsQoLSync = !hasMacDriverQoLRegistration(in: prefixURL)
        guard needsWow64Vc || needsQoLSync else {
            return nil
        }
        _ = try writeRegistryPatchFile(for: config, inside: prefixURL)
        return synthesizeApplyLaunchPlan(
            for: config,
            prefixURL: prefixURL,
            engine: engine,
            engineRootURL: engineRootURL,
            title: needsWow64Vc ? "Sync Wow64 VC++ & QoL Registry Keys" : "Sync Bottle QoL Registry Keys"
        )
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
