import Foundation
import NotOverModels

public struct AppTrampolineExporter: Sendable {
    public static func defaultExportDirectoryURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/NotOver Games", isDirectory: true)
    }

    public init() {}

    public func exportTrampoline(
        for game: GameProfile,
        notoverCLIURL: URL,
        destinationDirectoryURL: URL = AppTrampolineExporter.defaultExportDirectoryURL()
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDirectoryURL, withIntermediateDirectories: true)

        let safeName = Self.sanitizeAppBundleName(game.title)
        let bundleURL = destinationDirectoryURL.appendingPathComponent("\(safeName).app", isDirectory: true)
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let macosURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)

        if fm.fileExists(atPath: bundleURL.path) {
            try fm.removeItem(at: bundleURL)
        }
        try fm.createDirectory(at: macosURL, withIntermediateDirectories: true)

        let escapedCLI = Self.shellEscape(notoverCLIURL.standardizedFileURL.path)
        let launchScript = """
        #!/bin/sh
        set -eu
        exec \(escapedCLI) run "\(game.gameId.uuidString)"
        """
        let execURL = macosURL.appendingPathComponent("launch", isDirectory: false)
        try launchScript.write(to: execURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        let bundleIdSuffix = safeName
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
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
          <string>launch</string>
          <key>CFBundleIdentifier</key>
          <string>dev.notover.game.\(bundleIdSuffix.isEmpty ? "app" : bundleIdSuffix)</string>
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
