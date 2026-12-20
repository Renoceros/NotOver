import Foundation
import NotOverModels

/// Candidate executable discovered inside a Wine bottle after running an installer.
public struct InstallerExecutableCandidate: Sendable, Equatable, Identifiable {
    public let url: URL
    public let relativePath: String
    public let displayName: String
    public let modifiedAt: Date
    public let fileSizeBytes: UInt64
    public let isLikelyGameExecutable: Bool
    public let relevanceScore: Int

    public var id: String { url.path }

    public init(
        url: URL,
        relativePath: String,
        displayName: String,
        modifiedAt: Date,
        fileSizeBytes: UInt64,
        isLikelyGameExecutable: Bool,
        relevanceScore: Int
    ) {
        self.url = url
        self.relativePath = relativePath
        self.displayName = displayName
        self.modifiedAt = modifiedAt
        self.fileSizeBytes = fileSizeBytes
        self.isLikelyGameExecutable = isLikelyGameExecutable
        self.relevanceScore = relevanceScore
    }
}

/// Snapshot of `.exe` modification timestamps under `drive_c` used to isolate newly installed binaries.
public struct InstallerSnapshot: Sendable, Equatable {
    public let capturedAt: Date
    public let executables: [String: Date]

    public init(capturedAt: Date = Date(), executables: [String: Date]) {
        self.capturedAt = capturedAt
        self.executables = executables
    }
}

/// Orchestrates Heroic-style game installers (`.exe` and `.msi`) inside an isolated APFS bottle
/// while maintaining strict `Z:\` quarantine and discovering installed game executables.
public struct GameInstallerService: Sendable {
    private static let ignoredDriveCTopDirectories: Set<String> = [
        "windows",
        "temp"
    ]

    private static let noiseExecutableTokens: [String] = [
        "unins",
        "uninstall",
        "setup",
        "install",
        "redist",
        "vcredist",
        "dxsetup",
        "dotnet",
        "ndp4",
        "crashhandler",
        "unitycrashhandler",
        "crashpad",
        "backtrace",
        "ueprereq",
        "ue4prereq",
        "easyanticheat",
        "battleye",
        "updater",
        "helper",
        "reporter",
        "autorun",
        "touchup",
        "cleanup",
        "scriptinterpreter"
    ]

    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    /// Returns `true` when the given Windows `.exe` contains an Inno Setup signature in its headers/stub.
    public func isInnoSetupInstaller(installerURL: URL) -> Bool {
        let stdURL = installerURL.standardizedFileURL
        guard let handle = try? FileHandle(forReadingFrom: stdURL) else {
            return false
        }
        defer { try? handle.close() }
        guard let headData = try? handle.read(upToCount: 2 * 1024 * 1024) else {
            return false
        }
        return headData.range(of: Data("Inno Setup".utf8)) != nil
            || headData.range(of: Data("My Inno Setup".utf8)) != nil
    }

    /// Locates open-source `innoextract` on Homebrew/system paths if installed.
    public static func findInnoextractExecutable() -> URL? {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/innoextract",
            "/usr/local/bin/innoextract"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0), isDirectory: true).appendingPathComponent("innoextract") }
        for url in envPaths where fm.isExecutableFile(atPath: url.path) {
            return url
        }
        return nil
    }

    /// Computes a safe containment-checked installation directory under `prefix/drive_c/Games/`.
    public func defaultInstallTargetDirectory(prefixURL: URL, title: String) throws -> URL {
        let cleaned = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let folderName = cleaned.isEmpty ? "InstalledGame" : cleaned
        let driveCURL = prefixURL.standardizedFileURL.appendingPathComponent("drive_c", isDirectory: true)
        let gamesURL = driveCURL.appendingPathComponent("Games", isDirectory: true)
        let targetURL = gamesURL.appendingPathComponent(folderName, isDirectory: true).standardizedFileURL
        try paths.validateContainment(candidateURL: targetURL, inside: driveCURL)
        return targetURL
    }

    /// Unpacks an Inno Setup / GOG multi-part installer natively via open-source `innoextract`
    /// without invoking Wine's 32-bit `wow64cpu` setup wizard.
    public func runInnoextract(
        installerURL: URL,
        destinationDirectoryURL: URL,
        innoextractURL: URL,
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> Int32 {
        let stdInstallerURL = installerURL.standardizedFileURL
        let stdDestURL = destinationDirectoryURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: stdInstallerURL.path) else {
            throw NotOverError.fileNotFound(path: stdInstallerURL.path)
        }
        guard FileManager.default.isExecutableFile(atPath: innoextractURL.path) else {
            throw NotOverError.fileNotFound(path: innoextractURL.path)
        }

        try FileManager.default.createDirectory(at: stdDestURL, withIntermediateDirectories: true)

        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = innoextractURL
            process.currentDirectoryURL = stdInstallerURL.deletingLastPathComponent()
            process.arguments = [
                "--exclude-temp",
                "--gog",
                "--color=0",
                "--progress=0",
                "--output-dir",
                stdDestURL.path,
                stdInstallerURL.path
            ]

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            let handle = pipe.fileHandleForReading
            handle.readabilityHandler = { fileHandle in
                let data = fileHandle.availableData
                guard !data.isEmpty else { return }
                let text = String(decoding: data, as: UTF8.self)
                for line in text.split(whereSeparator: \.isNewline) where !line.isEmpty {
                    onOutputLine?(String(line))
                }
            }

            try process.run()
            process.waitUntilExit()
            handle.readabilityHandler = nil
            let trailing = handle.readDataToEndOfFile()
            if !trailing.isEmpty {
                let text = String(decoding: trailing, as: UTF8.self)
                for line in text.split(whereSeparator: \.isNewline) where !line.isEmpty {
                    onOutputLine?(String(line))
                }
            }
            return process.terminationStatus
        }.value
    }

    /// Synthesizes a `LaunchPlan` for a Windows `.exe` or `.msi` installer without disabling `Z:\` quarantine.
    /// If the installer resides outside `prefix/drive_c`, maps drive `i:` temporarily to its parent directory
    /// so companion installer assets (e.g., GOG `.bin` data chunks) remain accessible under `I:\`.
    public func synthesizeInstallerLaunchPlan(
        installerURL: URL,
        additionalArguments: [String] = [],
        bottle: inout BottleConfig,
        prefixURL: URL,
        engine: EngineManifest,
        engineRootURL: URL,
        bottleService: BottleCloneService = BottleCloneService()
    ) throws -> (plan: LaunchPlan, mappedTemporaryInstallerDrive: Bool) {
        let fm = FileManager.default
        let standardizedInstallerURL = installerURL.standardizedFileURL
        guard fm.fileExists(atPath: standardizedInstallerURL.path) else {
            throw NotOverError.fileNotFound(path: standardizedInstallerURL.path)
        }

        let ext = standardizedInstallerURL.pathExtension.lowercased()
        guard ext == "exe" || ext == "msi" else {
            throw NotOverError.configurationInvalid(
                reason: "Unsupported installer extension '.\(ext)'. Select a Windows .exe or .msi installer."
            )
        }

        let standardizedPrefixURL = prefixURL.standardizedFileURL
        let driveCURL = standardizedPrefixURL.appendingPathComponent("drive_c", isDirectory: true).standardizedFileURL
        let driveCPrefix = driveCURL.path.hasSuffix("/") ? driveCURL.path : "\(driveCURL.path)/"
        let isInsideDriveC = standardizedInstallerURL.path.hasPrefix(driveCPrefix)

        var mappedTemporaryInstallerDrive = false
        let installerParentDir = standardizedInstallerURL.deletingLastPathComponent().standardizedFileURL

        if !isInsideDriveC {
            let existingI = bottle.driveMappings?["i:"] ?? bottle.driveMappings?["I:"]
            if existingI == nil {
                mappedTemporaryInstallerDrive = true
            }
            try bottleService.configureGameDriveMapping(
                prefixURL: standardizedPrefixURL,
                driveLetter: "i:",
                targetDirectoryURL: installerParentDir
            )
            var mappings = bottle.driveMappings ?? [:]
            mappings["i:"] = installerParentDir.path
            bottle.driveMappings = mappings
        }

        let windowsDosPath = EnvironmentSynthesizer.resolveWindowsDosPath(
            for: standardizedInstallerURL,
            prefixURL: standardizedPrefixURL,
            driveMappings: bottle.driveMappings
        )

        guard let resolvedDosPath = windowsDosPath else {
            throw NotOverError.configurationInvalid(
                reason: "Failed to resolve DOS path for installer '\(standardizedInstallerURL.lastPathComponent)'."
            )
        }

        let resolved = engine.resolvedPaths(rootDirectory: engineRootURL)
        let wineLibURL = resolved.rootURL.appendingPathComponent("wine/lib", isDirectory: true).standardizedFileURL
        var dyldPaths: [String] = []
        for candidate in [resolved.unixLibDirURL.path, wineLibURL.path, "/usr/lib"] where !dyldPaths.contains(candidate) {
            dyldPaths.append(candidate)
        }

        var env: [String: String] = [
            "WINEPREFIX": standardizedPrefixURL.path,
            "WINELOADER": resolved.wineBinaryURL.path,
            "WINESERVER": resolved.wineserverBinaryURL.path,
            "WINEDEBUG": "-all",
            "WINEDLLOVERRIDES": "mscoree,mshtml=",
            "DYLD_FALLBACK_LIBRARY_PATH": dyldPaths.joined(separator: ":")
        ]
        if bottle.syncPrimitive == .msync {
            env["WINEMSYNC"] = "1"
        } else if bottle.syncPrimitive == .esync {
            env["WINEESYNC"] = "1"
        }

        let targetExecutableURL: URL
        let targetWindowsPath: String?
        let launchArguments: [String]

        if ext == "msi" {
            // Invoke Wine's builtin msiexec via argv[1] so Windows Installer packages run natively.
            targetExecutableURL = resolved.wineBinaryURL
            targetWindowsPath = nil
            launchArguments = ["msiexec", "/i", resolvedDosPath] + additionalArguments
        } else {
            targetExecutableURL = standardizedInstallerURL
            targetWindowsPath = resolvedDosPath
            launchArguments = additionalArguments
        }

        let plan = LaunchPlan(
            gameId: UUID(),
            title: "Installer \(standardizedInstallerURL.lastPathComponent)",
            bottleId: bottle.bottleId,
            engineId: engine.engineId,
            translationProfile: engine.translationProfile,
            prefixURL: standardizedPrefixURL,
            wineExecutableURL: resolved.wineBinaryURL,
            wineserverExecutableURL: resolved.wineserverBinaryURL,
            targetExecutableURL: targetExecutableURL,
            windowsExecutablePath: targetWindowsPath,
            workingDirectoryURL: installerParentDir,
            arguments: launchArguments,
            environment: env,
            dllStagingRules: [],
            steamAppIdToWrite: nil,
            graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
        )

        return (plan: plan, mappedTemporaryInstallerDrive: mappedTemporaryInstallerDrive)
    }

    /// Removes the temporary `i:` symlink mapped for external installer media once installation completes.
    public func cleanupTemporaryInstallerDriveMapping(
        bottle: inout BottleConfig,
        prefixURL: URL,
        bottleService: BottleCloneService = BottleCloneService()
    ) throws {
        var mappings = bottle.driveMappings ?? [:]
        mappings.removeValue(forKey: "i:")
        mappings.removeValue(forKey: "I:")
        bottle.driveMappings = mappings.isEmpty ? nil : mappings
        try bottleService.saveBottle(bottle)

        let iLink = prefixURL.standardizedFileURL
            .appendingPathComponent("dosdevices/i:", isDirectory: false)
        if (try? FileManager.default.attributesOfItem(atPath: iLink.path)) != nil {
            try? FileManager.default.removeItem(at: iLink)
        }
    }

    /// Captures `.exe` paths and modification dates inside `prefix/drive_c` (excluding Wine system dirs).
    public func snapshotDriveCExecutables(prefixURL: URL) -> InstallerSnapshot {
        let driveCURL = prefixURL.standardizedFileURL.appendingPathComponent("drive_c", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: driveCURL.path) else {
            return InstallerSnapshot(executables: [:])
        }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: driveCURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return InstallerSnapshot(executables: [:])
        }

        let driveCPrefix = driveCURL.path.hasSuffix("/") ? driveCURL.path : "\(driveCURL.path)/"
        var map: [String: Date] = [:]

        for case let itemURL as URL in enumerator {
            let stdPath = itemURL.standardizedFileURL.path
            guard stdPath.hasPrefix(driveCPrefix) else { continue }
            let relPath = String(stdPath.dropFirst(driveCPrefix.count))
            let firstComponent = relPath.split(separator: "/").first.map { String($0).lowercased() } ?? ""

            guard let values = try? itemURL.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true {
                if Self.ignoredDriveCTopDirectories.contains(firstComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values.isRegularFile == true,
                  itemURL.pathExtension.lowercased() == "exe",
                  !Self.ignoredDriveCTopDirectories.contains(firstComponent) else {
                continue
            }

            map[stdPath] = values.contentModificationDate ?? Date.distantPast
        }

        return InstallerSnapshot(executables: map)
    }

    /// Compares post-install `drive_c` against `before` and ranks newly created/modified game `.exe` candidates.
    public func diffAndRankNewExecutables(
        before: InstallerSnapshot,
        in prefixURL: URL,
        installerURL: URL? = nil,
        preferredTitle: String? = nil
    ) -> [InstallerExecutableCandidate] {
        let after = snapshotDriveCExecutables(prefixURL: prefixURL)
        let changedPaths = after.executables.compactMap { path, modDate -> String? in
            guard let oldDate = before.executables[path] else {
                return path
            }
            return modDate > oldDate ? path : nil
        }

        return rankExecutablePaths(
            changedPaths,
            datesByPath: after.executables,
            in: prefixURL,
            installerURL: installerURL,
            preferredTitle: preferredTitle
        )
    }

    /// Returns all non-system `.exe` files under `drive_c`, ranked by game relevance.
    public func discoverAllUserExecutables(
        in prefixURL: URL,
        installerURL: URL? = nil,
        preferredTitle: String? = nil
    ) -> [InstallerExecutableCandidate] {
        let snapshot = snapshotDriveCExecutables(prefixURL: prefixURL)
        return rankExecutablePaths(
            Array(snapshot.executables.keys),
            datesByPath: snapshot.executables,
            in: prefixURL,
            installerURL: installerURL,
            preferredTitle: preferredTitle
        )
    }

    // MARK: - Private Helpers

    private func rankExecutablePaths(
        _ paths: [String],
        datesByPath: [String: Date],
        in prefixURL: URL,
        installerURL: URL?,
        preferredTitle: String?
    ) -> [InstallerExecutableCandidate] {
        let fm = FileManager.default
        let driveCURL = prefixURL.standardizedFileURL.appendingPathComponent("drive_c", isDirectory: true)
        let driveCPrefix = driveCURL.path.hasSuffix("/") ? driveCURL.path : "\(driveCURL.path)/"
        let installerStdPath = installerURL?.standardizedFileURL.path

        let titleTokens = (preferredTitle ?? "")
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 3 }

        var candidates: [InstallerExecutableCandidate] = []
        for path in paths {
            if let installerStdPath, path == installerStdPath {
                continue
            }

            let url = URL(fileURLWithPath: path)
            let relPath = path.hasPrefix(driveCPrefix) ? String(path.dropFirst(driveCPrefix.count)) : url.lastPathComponent
            let baseName = url.deletingPathExtension().lastPathComponent
            let lowerName = baseName.lowercased()
            let lowerRel = relPath.lowercased()

            let attrs = try? fm.attributesOfItem(atPath: path)
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
            let modifiedAt = datesByPath[path] ?? (attrs?[.modificationDate] as? Date) ?? Date.distantPast

            let isNoise = Self.noiseExecutableTokens.contains { lowerName.contains($0) }
            var score = isNoise ? -100 : 20

            if !isNoise {
                if !titleTokens.isEmpty && titleTokens.contains(where: { lowerName.contains($0) || lowerRel.contains($0) }) {
                    score += 50
                }
                if lowerRel.hasPrefix("program files/")
                    || lowerRel.hasPrefix("program files (x86)/")
                    || lowerRel.hasPrefix("gog games/")
                    || lowerRel.hasPrefix("games/") {
                    score += 20
                }
                let depth = relPath.split(separator: "/").count
                if depth <= 3 {
                    score += 10
                }
                if size >= 500_000 {
                    score += 10
                }
            }

            candidates.append(
                InstallerExecutableCandidate(
                    url: url,
                    relativePath: relPath,
                    displayName: Self.deriveDisplayTitle(for: url, relativePath: relPath),
                    modifiedAt: modifiedAt,
                    fileSizeBytes: size,
                    isLikelyGameExecutable: !isNoise,
                    relevanceScore: score
                )
            )
        }

        return candidates.sorted { lhs, rhs in
            if lhs.relevanceScore != rhs.relevanceScore {
                return lhs.relevanceScore > rhs.relevanceScore
            }
            if lhs.modifiedAt != rhs.modifiedAt {
                return lhs.modifiedAt > rhs.modifiedAt
            }
            return lhs.relativePath < rhs.relativePath
        }
    }

    private static func deriveDisplayTitle(for exeURL: URL, relativePath: String) -> String {
        let exeBase = exeURL.deletingPathExtension().lastPathComponent
        let parts = relativePath.split(separator: "/").map(String.init)
        if parts.count >= 2 {
            let parent = parts[parts.count - 2]
            let lowerParent = parent.lowercased()
            if !["program files", "program files (x86)", "gog games", "games", "bin", "win64", "win32", "binaries", "x64", "x86", "app"].contains(lowerParent) {
                return parent
            }
            if parts.count >= 3 {
                let grandParent = parts[parts.count - 3]
                let lowerGrand = grandParent.lowercased()
                if !["program files", "program files (x86)", "gog games", "games", "bin", "win64", "win32", "binaries", "x64", "x86"].contains(lowerGrand) {
                    return grandParent
                }
            }
        }
        return exeBase
    }
}
