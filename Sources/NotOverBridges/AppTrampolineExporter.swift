import Foundation
import NotOverModels

public struct AppTrampolineExporter: Sendable {
    public static func defaultExportDirectoryURL() -> URL {
        let fm = FileManager.default
        let applicationsGamesURL = URL(fileURLWithPath: "/Applications/Games", isDirectory: true)
        if fm.fileExists(atPath: applicationsGamesURL.path) {
            if fm.isWritableFile(atPath: applicationsGamesURL.path) {
                return applicationsGamesURL
            }
        } else if fm.isWritableFile(atPath: "/Applications") {
            return applicationsGamesURL
        }

        return fallbackUserExportDirectoryURL()
    }

    public static func fallbackUserExportDirectoryURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Games", isDirectory: true)
    }

    public static func legacyUserExportDirectoryURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/NotOver Games", isDirectory: true)
    }

    public static func defaultSearchDirectories(extraDirectories: [URL] = []) -> [URL] {
        var candidates: [URL] = [
            URL(fileURLWithPath: "/Applications/Games", isDirectory: true),
            fallbackUserExportDirectoryURL(),
            legacyUserExportDirectoryURL()
        ]
        candidates.append(contentsOf: extraDirectories)
        var seen: Set<String> = []
        return candidates.filter { url in
            seen.insert(url.standardizedFileURL.path).inserted
        }
    }

    /// Discovers exported `.app` trampoline bundles referencing `gameId` inside the given directories.
    public func findExportedTrampolines(
        for gameId: UUID,
        searchDirectories: [URL] = AppTrampolineExporter.defaultSearchDirectories()
    ) -> [URL] {
        let fm = FileManager.default
        let targetNeedle = gameId.uuidString
        var matches: [URL] = []
        var seenPaths: Set<String> = []

        for dir in searchDirectories {
            guard fm.fileExists(atPath: dir.path),
                  let children = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for child in children where child.pathExtension.lowercased() == "app" {
                let launchURL = child.appendingPathComponent("Contents/MacOS/launch", isDirectory: false)
                guard let launchScript = try? String(contentsOf: launchURL, encoding: .utf8),
                      launchScript.contains(targetNeedle) else {
                    continue
                }
                let plistURL = child.appendingPathComponent("Contents/Info.plist", isDirectory: false)
                if let plistData = try? Data(contentsOf: plistURL),
                   let plistString = String(data: plistData, encoding: .utf8),
                   !plistString.contains("dev.notover.game.") {
                    continue
                }
                let path = child.standardizedFileURL.path
                if seenPaths.insert(path).inserted {
                    matches.append(child.standardizedFileURL)
                }
            }
        }
        return matches.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Removes all exported `.app` trampoline bundles referencing `gameId`, returning removed bundle URLs.
    @discardableResult
    public func removeExportedTrampolines(
        for gameId: UUID,
        searchDirectories: [URL] = AppTrampolineExporter.defaultSearchDirectories(),
        moveToTrash: Bool = true
    ) throws -> [URL] {
        let fm = FileManager.default
        let matches = findExportedTrampolines(for: gameId, searchDirectories: searchDirectories)
        var removed: [URL] = []

        for bundleURL in matches {
            if moveToTrash {
                do {
                    try fm.trashItem(at: bundleURL, resultingItemURL: nil)
                } catch {
                    if fm.fileExists(atPath: bundleURL.path) {
                        try fm.removeItem(at: bundleURL)
                    }
                }
            } else if fm.fileExists(atPath: bundleURL.path) {
                try fm.removeItem(at: bundleURL)
            }
            removed.append(bundleURL)
        }
        return removed
    }

    public init() {}

    public func exportTrampoline(
        for game: GameProfile,
        notoverCLIURL: URL,
        destinationDirectoryURL: URL = AppTrampolineExporter.defaultExportDirectoryURL(),
        bundleFileName: String? = nil,
        iconPNGData: Data? = nil,
        fallbackIconICNSURL: URL? = nil
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectoryURL, withIntermediateDirectories: true)

        let rawBundleStem: String
        if let bundleFileName, !bundleFileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = bundleFileName.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasSuffix(".app") {
                rawBundleStem = String(trimmed.dropLast(4))
            } else {
                rawBundleStem = trimmed
            }
        } else {
            rawBundleStem = game.title
        }

        let safeName = Self.sanitizeAppBundleName(rawBundleStem)
        let bundleURL = destinationDirectoryURL.appendingPathComponent("\(safeName).app", isDirectory: true)
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let macosURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        let resourcesURL = contentsURL.appendingPathComponent("Resources", isDirectory: true)

        if fm.fileExists(atPath: bundleURL.path) {
            try fm.removeItem(at: bundleURL)
        }
        try fm.createDirectory(at: macosURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: resourcesURL, withIntermediateDirectories: true)

        let escapedCLI = Self.shellEscape(notoverCLIURL.standardizedFileURL.path)
        let launchScript = """
        #!/bin/sh
        set -eu
        if [ ! -x \(escapedCLI) ]; then
          /usr/bin/osascript -e 'display alert "NotOver Launcher Missing" message "Could not find the NotOver runtime CLI. Open NotOver.app and export this shortcut again." as critical' >/dev/null 2>&1 || true
          exit 1
        fi
        /usr/bin/nohup \(escapedCLI) run "\(game.gameId.uuidString)" </dev/null >/dev/null 2>&1 &
        """
        let execURL = macosURL.appendingPathComponent("launch", isDirectory: false)
        try launchScript.write(to: execURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let iconURL = resourcesURL.appendingPathComponent("AppIcon.icns", isDirectory: false)
        let hasIcon = Self.writeAppIcon(
            iconPNGData: iconPNGData,
            customIconPath: game.customIconPath,
            fallbackIconICNSURL: fallbackIconICNSURL,
            to: iconURL
        )

        let bundleIdSuffix = Self.makeBundleIdentifierComponent(safeName)
        let iconPlistLine = hasIcon ? "\n  <key>CFBundleIconFile</key>\n  <string>AppIcon</string>" : ""
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>CFBundleDevelopmentRegion</key>
          <string>en</string>
          <key>CFBundleDisplayName</key>
          <string>\(Self.xmlEscape(game.title))</string>
          <key>CFBundleExecutable</key>
          <string>launch</string>\(iconPlistLine)
          <key>CFBundleIdentifier</key>
          <string>dev.notover.game.\(bundleIdSuffix)</string>
          <key>CFBundleInfoDictionaryVersion</key>
          <string>6.0</string>
          <key>CFBundleName</key>
          <string>\(Self.xmlEscape(game.title))</string>
          <key>CFBundlePackageType</key>
          <string>APPL</string>
          <key>CFBundleShortVersionString</key>
          <string>1.0</string>
          <key>CFBundleVersion</key>
          <string>1</string>
          <key>LSApplicationCategoryType</key>
          <string>public.app-category.games</string>
          <key>NSHighResolutionCapable</key>
          <true/>
        </dict>
        </plist>
        """
        try plist.write(
            to: contentsURL.appendingPathComponent("Info.plist", isDirectory: false),
            atomically: true,
            encoding: .utf8
        )

        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: bundleURL.path)
        Self.registerWithLaunchServices(bundleURL: bundleURL)

        return bundleURL
    }

    public static func sanitizeAppBundleName(_ raw: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/:\\\0")
        let cleaned = raw
            .components(separatedBy: disallowed)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "NotOver Game" : cleaned
    }

    private static func makeBundleIdentifierComponent(_ raw: String) -> String {
        let mapped = raw.lowercased().map { ch -> Character in
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                return ch
            }
            return "-"
        }
        var collapsed = ""
        collapsed.reserveCapacity(mapped.count)
        for ch in mapped {
            if ch == "-" {
                if !collapsed.isEmpty && collapsed.last != "-" {
                    collapsed.append(ch)
                }
            } else {
                collapsed.append(ch)
            }
        }
        let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "app" : trimmed
    }

    private static func writeAppIcon(
        iconPNGData: Data?,
        customIconPath: String?,
        fallbackIconICNSURL: URL?,
        to icnsDestinationURL: URL
    ) -> Bool {
        let fm = FileManager.default
        let resolvedSourceData: Data?
        if let iconPNGData, !iconPNGData.isEmpty {
            resolvedSourceData = iconPNGData
        } else if let customIconPath,
                  !customIconPath.isEmpty,
                  fm.fileExists(atPath: customIconPath),
                  let fileData = try? Data(contentsOf: URL(fileURLWithPath: customIconPath)) {
            resolvedSourceData = fileData
        } else {
            resolvedSourceData = nil
        }

        if let sourceData = resolvedSourceData,
           convertImageDataToICNS(sourceData, outputICNSURL: icnsDestinationURL) {
            return true
        }

        if let fallbackIconICNSURL,
           fm.fileExists(atPath: fallbackIconICNSURL.path) {
            try? fm.copyItem(at: fallbackIconICNSURL, to: icnsDestinationURL)
            return fm.fileExists(atPath: icnsDestinationURL.path)
        }
        return false
    }

    private static func convertImageDataToICNS(_ data: Data, outputICNSURL: URL) -> Bool {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-icns-\(UUID().uuidString)", isDirectory: true)
        let iconsetURL = tempRoot.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        let sourceURL = tempRoot.appendingPathComponent("source.img")
        let normalizedURL = tempRoot.appendingPathComponent("normalized.png")

        do {
            try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tempRoot) }

            try data.write(to: sourceURL, options: .atomic)

            // Normalize to a 1024x1024 transparent-padded PNG so wide/tall game covers render cleanly.
            guard runTool("/usr/bin/sips", arguments: ["-s", "format", "png", "-Z", "1024", sourceURL.path, "--out", normalizedURL.path]),
                  runTool("/usr/bin/sips", arguments: ["--padToHeightWidth", "1024", "1024", normalizedURL.path, "--out", normalizedURL.path]) else {
                return false
            }

            let iconSizes: [(filename: String, pixels: Int)] = [
                ("icon_16x16.png", 16),
                ("icon_16x16@2x.png", 32),
                ("icon_32x32.png", 32),
                ("icon_32x32@2x.png", 64),
                ("icon_128x128.png", 128),
                ("icon_128x128@2x.png", 256),
                ("icon_256x256.png", 256),
                ("icon_256x256@2x.png", 512),
                ("icon_512x512.png", 512),
                ("icon_512x512@2x.png", 1024)
            ]

            for entry in iconSizes {
                let targetPath = iconsetURL.appendingPathComponent(entry.filename).path
                guard runTool(
                    "/usr/bin/sips",
                    arguments: ["-s", "format", "png", "-z", "\(entry.pixels)", "\(entry.pixels)", normalizedURL.path, "--out", targetPath]
                ) else {
                    return false
                }
            }

            return runTool("/usr/bin/iconutil", arguments: ["-c", "icns", iconsetURL.path, "-o", outputICNSURL.path])
                && fm.fileExists(atPath: outputICNSURL.path)
        } catch {
            return false
        }
    }

    private static func registerWithLaunchServices(bundleURL: URL) {
        let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        guard FileManager.default.isExecutableFile(atPath: lsregisterPath) else { return }
        _ = runTool(lsregisterPath, arguments: ["-f", bundleURL.path])
    }

    @discardableResult
    private static func runTool(_ executablePath: String, arguments: [String]) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func shellEscape(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func xmlEscape(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
