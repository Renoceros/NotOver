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
        "crashreport",
        "unitycrashhandler",
        "crashpad",
        "backtrace",
        "ueprereq",
        "ue4prereq",
        "prereq",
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
        let loaderURL = resolved.preferredWineLoaderURL
        var env = resolved.baseRuntimeEnvironment(
            prefixURL: standardizedPrefixURL,
            syncPrimitive: bottle.syncPrimitive,
            wineDebug: "-all,err+module,err+ntoskrnl"
        )
        env["WINEDLLOVERRIDES"] = "mscoree,mshtml="

        let targetExecutableURL: URL
        let targetWindowsPath: String?
        let launchArguments: [String]

        if ext == "msi" {
            // Invoke Wine's builtin msiexec via argv[1] so Windows Installer packages run natively.
            targetExecutableURL = loaderURL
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
            wineExecutableURL: loaderURL,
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

    /// Returns all non-system `.exe` files under `drive_c` (plus optional scoped game directories),
    /// ranked by game relevance.
    public func discoverAllUserExecutables(
        in prefixURL: URL,
        additionalMappedDirectories: [URL] = [],
        installerURL: URL? = nil,
        preferredTitle: String? = nil
    ) -> [InstallerExecutableCandidate] {
        let snapshot = snapshotDriveCExecutables(prefixURL: prefixURL)
        var datesByPath = snapshot.executables
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]

        for mappedDir in additionalMappedDirectories {
            let stdDir = mappedDir.standardizedFileURL
            guard fm.fileExists(atPath: stdDir.path),
                  let enumerator = fm.enumerator(
                      at: stdDir,
                      includingPropertiesForKeys: Array(keys),
                      options: [.skipsHiddenFiles, .skipsPackageDescendants]
                  ) else {
                continue
            }
            var scannedCount = 0
            for case let itemURL as URL in enumerator {
                scannedCount += 1
                if scannedCount > 2000 { break }
                guard let values = try? itemURL.resourceValues(forKeys: keys),
                      values.isRegularFile == true,
                      itemURL.pathExtension.lowercased() == "exe" else {
                    continue
                }
                let stdPath = itemURL.standardizedFileURL.path
                if datesByPath[stdPath] == nil {
                    datesByPath[stdPath] = values.contentModificationDate ?? Date.distantPast
                }
            }
        }

        return rankExecutablePaths(
            Array(datesByPath.keys),
            datesByPath: datesByPath,
            in: prefixURL,
            installerURL: installerURL,
            preferredTitle: preferredTitle
        )
    }

    /// Chooses the primary game `.exe` from a list of downloaded/installed executables (e.g. Steam depot)
    /// using recipe hints and relevance scoring so redistributables and crash reporters are skipped.
    public func selectPrimaryExecutable(
        from executableURLs: [URL],
        relativeTo rootURL: URL,
        preferredTitle: String? = nil,
        relativePathHint: String? = nil
    ) -> URL? {
        guard !executableURLs.isEmpty else { return nil }
        let stdRoot = rootURL.standardizedFileURL
        let rootPrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : "\(stdRoot.path)/"

        if let rawHint = relativePathHint?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawHint.isEmpty {
            let normalizedHint = rawHint.replacingOccurrences(of: "\\", with: "/").lowercased()
            if let hinted = executableURLs.first(where: {
                let p = $0.standardizedFileURL.path.lowercased()
                return p.hasSuffix("/\(normalizedHint)") || $0.lastPathComponent.lowercased() == normalizedHint
            }) {
                return hinted
            }
        }

        let fm = FileManager.default
        var datesByPath: [String: Date] = [:]
        for url in executableURLs {
            let stdPath = url.standardizedFileURL.path
            let attrs = try? fm.attributesOfItem(atPath: stdPath)
            datesByPath[stdPath] = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
        }

        let ranked = rankExecutablePaths(
            Array(datesByPath.keys),
            datesByPath: datesByPath,
            in: stdRoot,
            relativeBasePrefix: rootPrefix,
            installerURL: nil,
            preferredTitle: preferredTitle
        )
        return ranked.first?.url ?? executableURLs.first
    }

    // MARK: - Private Helpers

    private func rankExecutablePaths(
        _ paths: [String],
        datesByPath: [String: Date],
        in prefixURL: URL,
        relativeBasePrefix: String? = nil,
        installerURL: URL?,
        preferredTitle: String?
    ) -> [InstallerExecutableCandidate] {
        let fm = FileManager.default
        let driveCURL = prefixURL.standardizedFileURL.appendingPathComponent("drive_c", isDirectory: true)
        let driveCPrefix = relativeBasePrefix ?? (driveCURL.path.hasSuffix("/") ? driveCURL.path : "\(driveCURL.path)/")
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

    // MARK: - Multi-Setup Ordering & Sibling Discovery

    /// Deterministically orders multiple installer `.exe`/`.msi` URLs into execution sequence:
    /// Base game installer -> Expansions / DLCs -> Patches / Updates -> Part numbers / Versions.
    public static func orderInstallerSequence(_ urls: [URL], preferredTitle: String? = nil) -> [URL] {
        var seen = Set<String>()
        let unique = urls.map(\.standardizedFileURL).filter { url in
            seen.insert(url.path).inserted
        }
        guard unique.count > 1 else { return unique }

        let descriptors = unique.map { InstallerSequenceDescriptor(url: $0, preferredTitle: preferredTitle) }
        let ordered = descriptors.sorted { lhs, rhs in
            let lhsEffectiveTier = lhs.effectiveTier(against: descriptors)
            let rhsEffectiveTier = rhs.effectiveTier(against: descriptors)
            if lhsEffectiveTier != rhsEffectiveTier {
                return lhsEffectiveTier < rhsEffectiveTier
            }
            if lhs.partIndex != rhs.partIndex {
                switch (lhs.partIndex, rhs.partIndex) {
                case let (a?, b?): return a < b
                case (.none, .some): return true
                case (.some, .none): return false
                case (.none, .none): break
                }
            }
            if lhs.wordTokens.count != rhs.wordTokens.count {
                return lhs.wordTokens.count < rhs.wordTokens.count
            }
            if let versionOrder = compareVersionTuples(lhs.versionNumbers, rhs.versionNumbers),
               versionOrder != .orderedSame {
                return versionOrder == .orderedAscending
            }
            return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
        }
        return ordered.map(\.url)
    }

    /// Scans the directory containing `installerURL` for sibling setup `.exe`/`.msi` packages belonging to the same game
    /// (for example, base Factorio setup + Space Age expansion setup) and returns the ordered sequence.
    public static func discoverSiblingInstallers(for installerURL: URL) -> [URL] {
        let cleanURL = installerURL.standardizedFileURL
        let fm = FileManager.default
        let parentDir = cleanURL.deletingLastPathComponent()
        guard let entries = try? fm.contentsOfDirectory(
            at: parentDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [cleanURL]
        }

        let seedDescriptor = InstallerSequenceDescriptor(url: cleanURL, preferredTitle: nil)
        var candidates: [URL] = [cleanURL]

        for entry in entries {
            let std = entry.standardizedFileURL
            if std == cleanURL { continue }
            let isReg = (try? std.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isReg else { continue }
            let ext = std.pathExtension.lowercased()
            guard ext == "exe" || ext == "msi" else { continue }
            let desc = InstallerSequenceDescriptor(url: std, preferredTitle: nil)
            guard desc.looksLikeInstaller else { continue }
            let overlap = seedDescriptor.anchorTokens.intersection(desc.anchorTokens)
            if !overlap.isEmpty {
                candidates.append(std)
            }
        }

        return orderInstallerSequence(candidates)
    }

    private struct InstallerSequenceDescriptor {
        private static let patchTokens: Set<String> = [
            "patch", "hotfix", "update", "upgrade", "fix"
        ]
        private static let dlcTokens: Set<String> = [
            "dlc", "expansion", "addon", "soundtrack", "ost", "season", "bonus", "artbook", "content"
        ]
        private static let genericBoilerplate: Set<String> = [
            "setup", "install", "installer", "win64", "win32", "win", "x64", "x86", "exe", "msi", "gog"
        ]

        let url: URL
        let fileName: String
        let wordTokens: Set<String>
        let anchorTokens: Set<String>
        let versionNumbers: [Int]
        let partIndex: Int?
        let explicitRoleTier: Int
        let looksLikeInstaller: Bool

        init(url: URL, preferredTitle: String?) {
            self.url = url
            self.fileName = url.lastPathComponent
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            let rawTokens = stem
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }

            var words: [String] = []
            var anchors: [String] = []
            var numbers: [Int] = []
            for tok in rawTokens {
                if let intVal = Int(tok) {
                    numbers.append(intVal)
                } else {
                    words.append(tok)
                    if tok.count >= 3 && !Self.genericBoilerplate.contains(tok)
                        && !Self.patchTokens.contains(tok) && !Self.dlcTokens.contains(tok) {
                        anchors.append(tok)
                    }
                }
            }
            if let title = preferredTitle {
                for tok in title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                where tok.count >= 3 && Int(tok) == nil && !Self.genericBoilerplate.contains(tok) {
                    _ = tok
                }
            }

            self.wordTokens = Set(words)
            self.anchorTokens = Set(anchors)
            self.versionNumbers = numbers
            self.looksLikeInstaller = words.contains("setup") || words.contains("install")
                || words.contains("patch") || words.contains("dlc") || words.contains("update")
                || url.pathExtension.lowercased() == "msi"

            var parsedPart: Int?
            for (idx, tok) in rawTokens.enumerated() {
                if (tok == "part" || tok == "disc" || tok == "disk" || tok == "step"),
                   idx + 1 < rawTokens.count, let num = Int(rawTokens[idx + 1]) {
                    parsedPart = num
                    break
                }
                for prefix in ["part", "disc", "disk", "step"] where tok.hasPrefix(prefix) {
                    let suffix = String(tok.dropFirst(prefix.count))
                    if let num = Int(suffix) {
                        parsedPart = num
                        break
                    }
                }
            }
            self.partIndex = parsedPart

            if !Self.patchTokens.isDisjoint(with: wordTokens) {
                self.explicitRoleTier = 2
            } else if !Self.dlcTokens.isDisjoint(with: wordTokens) {
                self.explicitRoleTier = 1
            } else {
                self.explicitRoleTier = 0
            }
        }

        func effectiveTier(against all: [InstallerSequenceDescriptor]) -> Int {
            if explicitRoleTier > 0 { return explicitRoleTier }
            let cleanSelf = wordTokens.subtracting(Self.genericBoilerplate)
            guard !cleanSelf.isEmpty else { return 0 }
            // If another installer has strictly fewer clean word tokens that are all present in ours
            // (e.g. "factorio" subset of "factorio space age"), treat ours as an expansion/add-on step.
            for other in all where other.url != self.url {
                let cleanOther = other.wordTokens.subtracting(Self.genericBoilerplate)
                if !cleanOther.isEmpty && cleanOther.isSubset(of: cleanSelf) && cleanOther.count < cleanSelf.count {
                    return 1
                }
            }
            return 0
        }
    }

    private static func compareVersionTuples(_ lhs: [Int], _ rhs: [Int]) -> ComparisonResult? {
        guard !lhs.isEmpty && !rhs.isEmpty else { return nil }
        let limit = min(lhs.count, rhs.count)
        for i in 0..<limit where lhs[i] != rhs[i] {
            return lhs[i] < rhs[i] ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }

    private static func deriveDisplayTitle(for exeURL: URL, relativePath: String) -> String {
        let exeBase = exeURL.deletingPathExtension().lastPathComponent
        let parts = relativePath.split(separator: "/").map(String.init)
        if parts.count >= 2 {
            let parent = parts[parts.count - 2]
            let lowerParent = parent.lowercased()
            if !["program files", "program files (x86)", "gog games", "games", "bin", "win64", "win32", "binaries", "x64", "x86", "app"].contains(lowerParent),
               !(lowerParent.hasPrefix("steam-") && lowerParent.dropFirst(6).allSatisfy(\.isNumber)) {
                return parent
            }
            if parts.count >= 3 {
                let grandParent = parts[parts.count - 3]
                let lowerGrand = grandParent.lowercased()
                if !["program files", "program files (x86)", "gog games", "games", "bin", "win64", "win32", "binaries", "x64", "x86"].contains(lowerGrand),
                   !(lowerGrand.hasPrefix("steam-") && lowerGrand.dropFirst(6).allSatisfy(\.isNumber)) {
                    return grandParent
                }
            }
        }
        return exeBase
    }
}
