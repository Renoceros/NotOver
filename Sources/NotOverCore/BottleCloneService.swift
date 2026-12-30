import Darwin
import Foundation
import NotOverModels

public struct BottleCloneService: Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func createBottle(
        displayName: String,
        engine: EngineManifest,
        engineRootURL: URL,
        windowsVersion: WindowsVersion = .win10,
        gameDirectoryToMap: URL? = nil
    ) throws -> (config: BottleConfig, bottleRootURL: URL, prefixURL: URL) {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw NotOverError.configurationInvalid(reason: "Bottle display name must not be empty.")
        }

        let fm = FileManager.default
        try fm.createDirectory(at: paths.bottlesDirURL, withIntermediateDirectories: true)

        let bottleId = UUID()
        let bottleRootURL = paths.bottlesDirURL.appendingPathComponent(bottleId.uuidString, isDirectory: true)
        try paths.validateContainment(candidateURL: bottleRootURL, inside: paths.bottlesDirURL)

        let prefixURL = bottleRootURL.appendingPathComponent("prefix", isDirectory: true)
        try fm.createDirectory(at: bottleRootURL, withIntermediateDirectories: true)

        let resolvedEngine = engine.resolvedPaths(rootDirectory: engineRootURL)
        let templateURL = resolvedEngine.goldenTemplatePrefixDirURL
        var clonedDigest: String?

        do {
            if fm.fileExists(atPath: templateURL.path) {
                let rc = clonefile(templateURL.path, prefixURL.path, 0)
                if rc != 0 {
                    let err = errno
                    throw NotOverError.clonefileFailed(
                        source: templateURL.path,
                        destination: prefixURL.path,
                        errnoCode: err
                    )
                }
                let driveCURL = prefixURL.appendingPathComponent("drive_c", isDirectory: true)
                let dosdevicesURL = prefixURL.appendingPathComponent("dosdevices", isDirectory: true)
                try fm.createDirectory(at: driveCURL, withIntermediateDirectories: true)
                try fm.createDirectory(at: dosdevicesURL, withIntermediateDirectories: true)

                if Self.isValidSha256Hex(engine.provenance.archiveSha256) {
                    clonedDigest = engine.provenance.archiveSha256
                }
            } else {
                let system32URL = prefixURL.appendingPathComponent("drive_c/windows/system32", isDirectory: true)
                let dosdevicesURL = prefixURL.appendingPathComponent("dosdevices", isDirectory: true)
                try fm.createDirectory(at: system32URL, withIntermediateDirectories: true)
                try fm.createDirectory(at: dosdevicesURL, withIntermediateDirectories: true)
            }

            var driveMappings: [String: String]?
            if let gameDirectoryToMap {
                let standardizedGameDir = gameDirectoryToMap.standardizedFileURL
                try configureGameDriveMapping(
                    prefixURL: prefixURL,
                    driveLetter: "g:",
                    targetDirectoryURL: standardizedGameDir
                )
                driveMappings = ["g:": standardizedGameDir.path]
            }

            try enforceDosDevicesHygiene(prefixURL: prefixURL, driveMappings: driveMappings)

            let timestamp = Self.iso8601Now()
            var config = BottleConfig(
                bottleId: bottleId,
                displayName: trimmedName,
                createdAtUtc: timestamp,
                updatedAtUtc: timestamp,
                engineId: engine.engineId,
                clonedFromTemplateSha256: clonedDigest,
                windowsVersion: windowsVersion,
                syncPrimitive: .msync,
                displayConfig: BottleDisplayConfig(),
                shaderVaultEnabled: true,
                installedVerbs: [],
                driveMappings: driveMappings,
                environmentOverrides: [:]
            )

            _ = try syncExternalVolumesIfNeeded(bottle: &config, prefixURL: prefixURL)
            try enforceDosDevicesHygiene(prefixURL: prefixURL, driveMappings: config.driveMappings)
            try writeBottleConfigAtomically(config, inside: bottleRootURL)
            return (config: config, bottleRootURL: bottleRootURL, prefixURL: prefixURL)
        } catch {
            try? fm.removeItem(at: bottleRootURL)
            throw error
        }
    }

    public func configureGameDriveMapping(
        prefixURL: URL,
        driveLetter: String = "g:",
        targetDirectoryURL: URL
    ) throws {
        let normalizedDrive = try Self.normalizeDriveLetter(driveLetter)
        guard normalizedDrive != "c:" else {
            throw NotOverError.configurationInvalid(reason: "Drive C: is reserved for drive_c.")
        }

        let fm = FileManager.default
        let dosdevicesURL = prefixURL.appendingPathComponent("dosdevices", isDirectory: true)
        try paths.validateContainment(candidateURL: dosdevicesURL, inside: prefixURL)
        try fm.createDirectory(at: dosdevicesURL, withIntermediateDirectories: true)

        let linkURL = dosdevicesURL.appendingPathComponent(normalizedDrive, isDirectory: false)

        if (try? fm.attributesOfItem(atPath: linkURL.path)) != nil {
            try fm.removeItem(at: linkURL)
        }
        try fm.createSymbolicLink(
            atPath: linkURL.path,
            withDestinationPath: targetDirectoryURL.standardizedFileURL.path
        )
    }

    public func listBottles() throws -> [BottleConfig] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.bottlesDirURL.path) else {
            return []
        }

        let entries = try fm.contentsOfDirectory(
            at: paths.bottlesDirURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        let decoder = JSONDecoder()
        var configs: [BottleConfig] = []

        for entryURL in entries {
            try paths.validateContainment(candidateURL: entryURL, inside: paths.bottlesDirURL)
            let configURL = entryURL.appendingPathComponent("bottle.json", isDirectory: false)
            guard fm.fileExists(atPath: configURL.path) else { continue }

            let data = try Data(contentsOf: configURL)
            let config = try decoder.decode(BottleConfig.self, from: data)
            guard config.schemaVersion == BottleConfig.currentSchemaVersion else {
                throw NotOverError.schemaMismatch(
                    expected: BottleConfig.currentSchemaVersion,
                    actual: config.schemaVersion
                )
            }
            configs.append(config)
        }

        return configs.sorted { lhs, rhs in
            if lhs.createdAtUtc != rhs.createdAtUtc {
                return lhs.createdAtUtc < rhs.createdAtUtc
            }
            return lhs.bottleId.uuidString < rhs.bottleId.uuidString
        }
    }

    public func loadBottle(id: UUID) throws -> (config: BottleConfig, bottleRootURL: URL, prefixURL: URL) {
        let bottleRootURL = paths.bottlesDirURL.appendingPathComponent(id.uuidString, isDirectory: true)
        try paths.validateContainment(candidateURL: bottleRootURL, inside: paths.bottlesDirURL)

        let configURL = bottleRootURL.appendingPathComponent("bottle.json", isDirectory: false)
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            throw NotOverError.bottleNotFound(bottleId: id)
        }

        let data = try Data(contentsOf: configURL)
        let config = try JSONDecoder().decode(BottleConfig.self, from: data)
        guard config.schemaVersion == BottleConfig.currentSchemaVersion else {
            throw NotOverError.schemaMismatch(
                expected: BottleConfig.currentSchemaVersion,
                actual: config.schemaVersion
            )
        }

        let prefixURL = bottleRootURL.appendingPathComponent("prefix", isDirectory: true)
        return (config: config, bottleRootURL: bottleRootURL, prefixURL: prefixURL)
    }

    public func saveBottle(_ config: BottleConfig) throws {
        guard config.schemaVersion == BottleConfig.currentSchemaVersion else {
            throw NotOverError.schemaMismatch(
                expected: BottleConfig.currentSchemaVersion,
                actual: config.schemaVersion
            )
        }

        let bottleRootURL = paths.bottlesDirURL.appendingPathComponent(config.bottleId.uuidString, isDirectory: true)
        try paths.validateContainment(candidateURL: bottleRootURL, inside: paths.bottlesDirURL)
        try FileManager.default.createDirectory(at: bottleRootURL, withIntermediateDirectories: true)

        let prefixURL = bottleRootURL.appendingPathComponent("prefix", isDirectory: true)
        if FileManager.default.fileExists(atPath: prefixURL.path) {
            try enforceDosDevicesHygiene(prefixURL: prefixURL, driveMappings: config.driveMappings)
        }

        var updated = config
        updated.updatedAtUtc = Self.iso8601Now()
        try writeBottleConfigAtomically(updated, inside: bottleRootURL)
    }

    /// Returns mounted local external volumes (e.g. `/Volumes/MySSD`), excluding internal/root volumes and hidden cryptexes.
    public static func discoverExternalVolumes() -> [URL] {
        let keys: Set<URLResourceKey> = [
            .volumeIsInternalKey,
            .volumeIsRootFileSystemKey,
            .volumeIsLocalKey,
            .volumeIsBrowsableKey
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys),
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        return urls.compactMap { url in
            let std = url.standardizedFileURL
            guard std.path.hasPrefix("/Volumes/"),
                  let values = try? std.resourceValues(forKeys: keys),
                  values.volumeIsRootFileSystem != true,
                  values.volumeIsInternal == false,
                  values.volumeIsLocal == true,
                  values.volumeIsBrowsable == true else {
                return nil
            }
            return std
        }
        .sorted { $0.path < $1.path }
    }

    /// Ensures every currently mounted external drive is exposed under a free Windows drive letter (`e:`, `f:`, `h:`...)
    /// without altering `z:` quarantine, `c:`, `d:`, `g:`, or existing explicit drive mappings.
    @discardableResult
    public func syncExternalVolumesIfNeeded(
        bottle: inout BottleConfig,
        prefixURL: URL,
        externalVolumes: [URL] = BottleCloneService.discoverExternalVolumes()
    ) throws -> Bool {
        guard !externalVolumes.isEmpty else { return false }

        let candidateLetters = ["e:", "f:", "h:", "i:", "j:", "k:", "m:", "n:", "o:", "p:"]
        var mappings = bottle.driveMappings ?? [:]
        var usedLetters = Set(mappings.keys.map { $0.lowercased() })
        var existingPaths = Set(mappings.values.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        var modified = false

        for volumeURL in externalVolumes {
            let stdPath = volumeURL.standardizedFileURL.path
            if existingPaths.contains(stdPath) {
                continue
            }
            guard let letter = candidateLetters.first(where: { !usedLetters.contains($0) }) else {
                break
            }
            try configureGameDriveMapping(
                prefixURL: prefixURL,
                driveLetter: letter,
                targetDirectoryURL: volumeURL.standardizedFileURL
            )
            mappings[letter] = stdPath
            usedLetters.insert(letter)
            existingPaths.insert(stdPath)
            modified = true
        }

        if modified {
            bottle.driveMappings = mappings
        }
        return modified
    }

    /// Infers the logical game root directory for a Windows executable residing outside `drive_c`,
    /// walking up past nested engine/architecture subdirectories (`Binaries/Win64`, `bin/x64`,
    /// `Engine/Extras/...`, or `steam-<appId>`) so relative descriptors such as `../../Game.uproject`
    /// resolve cleanly inside Wine drive mappings.
    public static func inferGameRootDirectory(for executableURL: URL) -> URL {
        let fm = FileManager.default
        let stdExe = executableURL.standardizedFileURL
        let exeDir = stdExe.deletingLastPathComponent()

        // 1. Existing/legacy external Steam depot root (`.../steam-<appId>/...`).
        var cursor = exeDir
        while cursor.path != "/" && !cursor.path.isEmpty {
            let name = cursor.lastPathComponent.lowercased()
            if name.hasPrefix("steam-") {
                let suffix = name.dropFirst(6)
                if !suffix.isEmpty && suffix.allSatisfy(\.isNumber) {
                    return cursor
                }
            }
            let parent = cursor.deletingLastPathComponent()
            if parent == cursor { break }
            cursor = parent
        }

        // 2. Unreal Engine layout (`<GameRoot>/<Project>/Binaries/Win64/*-Win64-Shipping.exe` or `<GameRoot>/Engine/...`).
        let comps = exeDir.pathComponents
        if let engineIdx = comps.lastIndex(where: { $0.caseInsensitiveCompare("Engine") == .orderedSame }),
           engineIdx >= 1 {
            let candidateRoot = URL(fileURLWithPath: NSString.path(withComponents: Array(comps.prefix(engineIdx))))
                .standardizedFileURL
            if fm.fileExists(atPath: candidateRoot.appendingPathComponent("Engine", isDirectory: true).path) {
                return candidateRoot
            }
        }

        if comps.count >= 2 {
            let archFolder = comps[comps.count - 1].lowercased()
            let binariesFolder = comps[comps.count - 2].lowercased()
            if binariesFolder == "binaries", ["win64", "win32", "x64", "x86"].contains(archFolder) {
                let projectDir = exeDir.deletingLastPathComponent().deletingLastPathComponent()
                let gameRoot = projectDir.deletingLastPathComponent()
                if fm.fileExists(atPath: gameRoot.appendingPathComponent("Engine", isDirectory: true).path) {
                    return gameRoot
                }
                let hasUProject = ((try? fm.contentsOfDirectory(atPath: projectDir.path)) ?? [])
                    .contains { $0.lowercased().hasSuffix(".uproject") }
                if hasUProject
                    || fm.fileExists(atPath: projectDir.appendingPathComponent("Content", isDirectory: true).path) {
                    return projectDir
                }
            }
        }

        // 3. Common `<GameRoot>/bin/<arch>/<game>.exe` layout (e.g. Factorio `bin/x64/factorio.exe`).
        if comps.count >= 2 {
            let archFolder = comps[comps.count - 1].lowercased()
            let binFolder = comps[comps.count - 2].lowercased()
            if binFolder == "bin", ["x64", "x86", "win64", "win32"].contains(archFolder) {
                return exeDir.deletingLastPathComponent().deletingLastPathComponent()
            }
        }

        return exeDir
    }

    /// Maps `g:` to `executableURL`'s inferred game root directory when the executable resides outside `drive_c`
    /// and is not already covered by an existing scoped drive mapping (such as a mounted SSD folder).
    @discardableResult
    public func ensureExecutableDirectoryMappedIfNeeded(
        for executableURL: URL,
        bottle: inout BottleConfig,
        prefixURL: URL,
        externalVolumes: [URL] = BottleCloneService.discoverExternalVolumes()
    ) throws -> Bool {
        var modified = try syncExternalVolumesIfNeeded(
            bottle: &bottle,
            prefixURL: prefixURL,
            externalVolumes: externalVolumes
        )
        let cleanURL = executableURL.standardizedFileURL
        let exeDir = cleanURL.deletingLastPathComponent()
        let inferredRoot = Self.inferGameRootDirectory(for: cleanURL)

        if EnvironmentSynthesizer.resolveWindowsDosPath(
            for: cleanURL,
            prefixURL: prefixURL,
            driveMappings: bottle.driveMappings
        ) != nil {
            if inferredRoot != exeDir,
               let existingG = bottle.driveMappings?["g:"] ?? bottle.driveMappings?["G:"] {
                let stdExistingG = URL(fileURLWithPath: existingG).standardizedFileURL
                let rootPrefix = inferredRoot.path.hasSuffix("/") ? inferredRoot.path : "\(inferredRoot.path)/"
                if stdExistingG == exeDir && stdExistingG.path.hasPrefix(rootPrefix) {
                    try configureGameDriveMapping(
                        prefixURL: prefixURL,
                        driveLetter: "g:",
                        targetDirectoryURL: inferredRoot
                    )
                    var mappings = bottle.driveMappings ?? [:]
                    mappings.removeValue(forKey: "G:")
                    mappings["g:"] = inferredRoot.path
                    bottle.driveMappings = mappings
                    return true
                }
            }
            return modified
        }

        try configureGameDriveMapping(
            prefixURL: prefixURL,
            driveLetter: "g:",
            targetDirectoryURL: inferredRoot
        )
        var mappings = bottle.driveMappings ?? [:]
        mappings["g:"] = inferredRoot.path
        bottle.driveMappings = mappings
        modified = true
        return modified
    }

    public func deleteBottle(id: UUID) throws {
        let bottleRootURL = paths.bottlesDirURL.appendingPathComponent(id.uuidString, isDirectory: true)
        try paths.validateContainment(candidateURL: bottleRootURL, inside: paths.bottlesDirURL)

        let resolvedParent = AppPaths.canonicalPath(for: paths.bottlesDirURL, depth: 0)
        let resolvedCandidate = AppPaths.canonicalPath(for: bottleRootURL, depth: 0)
        guard resolvedCandidate != resolvedParent else {
            throw NotOverError.pathEscapeDetected(
                path: bottleRootURL.path,
                allowedRoot: paths.bottlesDirURL.path
            )
        }

        let fm = FileManager.default
        guard (try? fm.attributesOfItem(atPath: bottleRootURL.path)) != nil else {
            throw NotOverError.bottleNotFound(bottleId: id)
        }

        try fm.removeItem(at: bottleRootURL)
    }

    // MARK: - Private Helpers

    private func enforceDosDevicesHygiene(prefixURL: URL, driveMappings: [String: String]?) throws {
        let fm = FileManager.default
        let dosdevicesURL = prefixURL.appendingPathComponent("dosdevices", isDirectory: true)
        try fm.createDirectory(at: dosdevicesURL, withIntermediateDirectories: true)

        // Ensure c: -> ../drive_c
        let cLinkURL = dosdevicesURL.appendingPathComponent("c:", isDirectory: false)
        let currentCDest = try? fm.destinationOfSymbolicLink(atPath: cLinkURL.path)
        if currentCDest != "../drive_c" {
            if (try? fm.attributesOfItem(atPath: cLinkURL.path)) != nil {
                try fm.removeItem(at: cLinkURL)
            }
            try fm.createSymbolicLink(atPath: cLinkURL.path, withDestinationPath: "../drive_c")
        }

        // Enforce Z:\ quarantine unless explicitly mapped in driveMappings
        let normalizedMappings: [String: String] = Dictionary(
            uniqueKeysWithValues: (driveMappings ?? [:]).map { ($0.key.lowercased(), $0.value) }
        )

        if let zTarget = normalizedMappings["z:"] {
            try configureGameDriveMapping(
                prefixURL: prefixURL,
                driveLetter: "z:",
                targetDirectoryURL: URL(fileURLWithPath: zTarget)
            )
        } else {
            let zLinkURL = dosdevicesURL.appendingPathComponent("z:", isDirectory: false)
            if (try? fm.attributesOfItem(atPath: zLinkURL.path)) != nil {
                try fm.removeItem(at: zLinkURL)
            }
        }

        // Materialize any other configured drive mappings
        for (drive, hostPath) in normalizedMappings where drive != "c:" && drive != "z:" {
            try configureGameDriveMapping(
                prefixURL: prefixURL,
                driveLetter: drive,
                targetDirectoryURL: URL(fileURLWithPath: hostPath)
            )
        }

        // Prune removed custom external-folder drive symlinks (`e:`..`y:`), preserving `c:`, `d:`, and `d::`.
        if let entries = try? fm.contentsOfDirectory(at: dosdevicesURL, includingPropertiesForKeys: nil) {
            for entry in entries {
                let name = entry.lastPathComponent.lowercased()
                guard name.count == 2,
                      let letter = name.first, name.last == ":",
                      letter >= "e", letter <= "y",
                      normalizedMappings[name] == nil,
                      (try? fm.attributesOfItem(atPath: entry.path)[.type] as? FileAttributeType) == .typeSymbolicLink else {
                    continue
                }
                try? fm.removeItem(at: entry)
            }
        }
    }

    private func writeBottleConfigAtomically(_ config: BottleConfig, inside bottleRootURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        let configURL = bottleRootURL.appendingPathComponent("bottle.json", isDirectory: false)
        try data.write(to: configURL, options: [.atomic])
    }

    private static func normalizeDriveLetter(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidate = trimmed.hasSuffix(":") ? trimmed : "\(trimmed):"
        guard candidate.count == 2,
              let letter = candidate.first,
              letter >= "a", letter <= "z",
              candidate.last == ":" else {
            throw NotOverError.configurationInvalid(reason: "Invalid DOS drive letter '\(raw)'.")
        }
        return candidate
    }

    private static func isValidSha256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x66)
        }
    }

    private static func iso8601Now() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}
