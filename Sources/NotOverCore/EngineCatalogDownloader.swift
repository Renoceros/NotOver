import CryptoKit
import Foundation
import NotOverModels

public struct EngineCatalogEntry: Codable, Sendable, Equatable, Identifiable {
    public let engineId: String
    public let displayName: String
    public let version: String
    public let translationProfile: TranslationProfile
    public let downloadURL: URL
    public let sha256: String
    public let sizeBytes: Int64
    public let releaseNotes: String?

    public var id: String { engineId }

    public init(
        engineId: String,
        displayName: String,
        version: String,
        translationProfile: TranslationProfile,
        downloadURL: URL,
        sha256: String,
        sizeBytes: Int64,
        releaseNotes: String? = nil
    ) {
        self.engineId = engineId
        self.displayName = displayName
        self.version = version
        self.translationProfile = translationProfile
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.releaseNotes = releaseNotes
    }
}

public struct EngineCatalogIndex: Codable, Sendable, Equatable {
    public let schemaVersion: String
    public let entries: [EngineCatalogEntry]

    public init(schemaVersion: String = "1.0.0", entries: [EngineCatalogEntry]) {
        self.schemaVersion = schemaVersion
        self.entries = entries
    }
}

public struct EngineCatalogDownloader: Sendable {
    public let paths: AppPaths
    public let cacheDirURL: URL

    public init(
        paths: AppPaths = AppPaths(),
        cacheDirURL: URL? = nil
    ) {
        self.paths = paths
        if let cacheDirURL {
            self.cacheDirURL = cacheDirURL.standardizedFileURL
        } else {
            self.cacheDirURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/NotOver/Engines", isDirectory: true)
                .standardizedFileURL
        }
    }

    public func fetchCatalog(from catalogURL: URL) async throws -> [EngineCatalogEntry] {
        let data: Data
        if catalogURL.isFileURL {
            data = try Data(contentsOf: catalogURL)
        } else {
            let (downloadedData, response) = try await URLSession.shared.data(from: catalogURL)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NotOverError.configurationInvalid(
                    reason: "Engine catalog request failed with HTTP \(http.statusCode) for \(catalogURL.absoluteString)"
                )
            }
            data = downloadedData
        }

        let index = try JSONDecoder().decode(EngineCatalogIndex.self, from: data)
        return index.entries.sorted { $0.engineId < $1.engineId }
    }

    @discardableResult
    public func verifyArchiveSHA256(at fileURL: URL, expectedHex: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }

        let actualHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let normalizedExpected = expectedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedExpected.isEmpty, actualHex == normalizedExpected else {
            throw NotOverError.configurationInvalid(
                reason: "Engine archive SHA-256 mismatch (expected \(normalizedExpected), got \(actualHex))"
            )
        }
        return actualHex
    }

    public func installEngine(entry: EngineCatalogEntry) async throws -> (manifest: EngineManifest, rootURL: URL) {
        try paths.ensureDirectoriesExist()
        let fm = FileManager.default
        try fm.createDirectory(at: cacheDirURL, withIntermediateDirectories: true)

        let archiveName = entry.downloadURL.lastPathComponent.isEmpty
            ? "\(entry.engineId).tar.gz"
            : entry.downloadURL.lastPathComponent
        let cachedArchiveURL = cacheDirURL.appendingPathComponent("\(entry.engineId)-\(archiveName)")

        if !fm.fileExists(atPath: cachedArchiveURL.path) {
            if entry.downloadURL.isFileURL {
                try fm.copyItem(at: entry.downloadURL, to: cachedArchiveURL)
            } else {
                let (tempURL, response) = try await URLSession.shared.download(from: entry.downloadURL)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NotOverError.configurationInvalid(
                        reason: "Engine download failed with HTTP \(http.statusCode) for \(entry.engineId)"
                    )
                }
                if fm.fileExists(atPath: cachedArchiveURL.path) {
                    try fm.removeItem(at: cachedArchiveURL)
                }
                try fm.moveItem(at: tempURL, to: cachedArchiveURL)
            }
        }

        do {
            _ = try verifyArchiveSHA256(at: cachedArchiveURL, expectedHex: entry.sha256)
        } catch {
            try? fm.removeItem(at: cachedArchiveURL)
            throw error
        }

        let stagingURL = paths.enginesDirURL.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try paths.validateContainment(candidateURL: stagingURL, inside: paths.enginesDirURL)
        try fm.createDirectory(at: stagingURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingURL) }

        try extractArchive(at: cachedArchiveURL, into: stagingURL)
        return try finalizeExtractedEngine(from: stagingURL)
    }

    /// Installs compressed (`.tar.gz`, `.tgz`, `.tar.xz`) or uncompressed engine bundles found in
    /// `bundledEnginesDir` when missing or when a newer companion `<engineId>.manifest.json` ships a
    /// different `provenance.archiveSha256` than the installed engine (preserving `template-prefix` when
    /// absent from the archive).
    @discardableResult
    public func installBundledEnginesIfNeeded(
        from bundledEnginesDir: URL
    ) async throws -> [(manifest: EngineManifest, rootURL: URL)] {
        try paths.ensureDirectoriesExist()
        let existing = try await EngineRegistryActor(paths: paths).discoverEngines()
        let existingById = Dictionary(uniqueKeysWithValues: existing.map { ($0.manifest.engineId, $0) })

        let fm = FileManager.default
        guard fm.fileExists(atPath: bundledEnginesDir.path) else {
            return existing
        }

        let items = try fm.contentsOfDirectory(
            at: bundledEnginesDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).sorted { $0.lastPathComponent < $1.lastPathComponent }

        let companionManifests = items.filter { $0.lastPathComponent.hasSuffix(".manifest.json") }
        let needsUpdateById: [String: Bool] = Dictionary(uniqueKeysWithValues: companionManifests.compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let bundledManifest = try? JSONDecoder().decode(EngineManifest.self, from: data) else {
                return nil
            }
            guard let current = existingById[bundledManifest.engineId] else {
                return (bundledManifest.engineId, true)
            }
            return (bundledManifest.engineId, current.manifest.provenance.archiveSha256 != bundledManifest.provenance.archiveSha256)
        })

        // Preserve existing contract: if engines already exist and no companion manifest reports a
        // newer archive digest, skip re-extracting archives.
        if !existing.isEmpty && !needsUpdateById.values.contains(true) {
            return existing
        }

        var installed: [(manifest: EngineManifest, rootURL: URL)] = []
        for item in items {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let lowerName = item.lastPathComponent.lowercased()
            if lowerName.hasSuffix(".manifest.json") { continue }

            let archiveEngineId: String? = [
                ".tar.gz", ".tgz", ".tar.xz", ".txz", ".tar.zst", ".tzst"
            ].first(where: { lowerName.hasSuffix($0) }).map { suffix in
                String(item.lastPathComponent.dropLast(suffix.count))
            }
            let engineKey = isDir ? item.lastPathComponent : (archiveEngineId ?? "")
            if !existing.isEmpty && needsUpdateById[engineKey] != true {
                continue
            }

            let stagingURL = paths.enginesDirURL.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
            try paths.validateContainment(candidateURL: stagingURL, inside: paths.enginesDirURL)
            try fm.createDirectory(at: stagingURL, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: stagingURL) }

            if isDir {
                guard fm.fileExists(atPath: item.appendingPathComponent("manifest.json").path) else {
                    continue
                }
                let copyTarget = stagingURL.appendingPathComponent(item.lastPathComponent, isDirectory: true)
                try fm.copyItem(at: item, to: copyTarget)
                installed.append(try finalizeExtractedEngine(from: stagingURL))
            } else if archiveEngineId != nil {
                try extractArchive(at: item, into: stagingURL)
                installed.append(try finalizeExtractedEngine(from: stagingURL))
            }
        }
        return installed.isEmpty ? existing : installed
    }

    private func finalizeExtractedEngine(
        from stagingURL: URL
    ) throws -> (manifest: EngineManifest, rootURL: URL) {
        let fm = FileManager.default
        let extractedRootURL = try locateExtractedEngineRoot(in: stagingURL)
        let manifestURL = extractedRootURL.appendingPathComponent("manifest.json", isDirectory: false)
        let manifestData = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(EngineManifest.self, from: manifestData)

        guard manifest.schemaVersion == EngineManifest.currentSchemaVersion else {
            throw NotOverError.schemaMismatch(
                expected: EngineManifest.currentSchemaVersion,
                actual: manifest.schemaVersion
            )
        }
        guard manifest.provenance.fossOnlyVerified else {
            throw NotOverError.configurationInvalid(
                reason: "Engine '\(manifest.engineId)' failed FOSS provenance check."
            )
        }

        let destinationURL = paths.enginesDirURL
            .appendingPathComponent(manifest.engineId, isDirectory: true)
            .standardizedFileURL
        try paths.validateContainment(candidateURL: destinationURL, inside: paths.enginesDirURL)

        let existingTemplateURL = destinationURL.appendingPathComponent("template-prefix", isDirectory: true)
        let extractedTemplateURL = extractedRootURL.appendingPathComponent("template-prefix", isDirectory: true)
        var preservedTemplateURL: URL?
        if fm.fileExists(atPath: existingTemplateURL.path) && !fm.fileExists(atPath: extractedTemplateURL.path) {
            let stashURL = stagingURL.appendingPathComponent(".preserved-template-prefix", isDirectory: true)
            try fm.moveItem(at: existingTemplateURL, to: stashURL)
            preservedTemplateURL = stashURL
        }

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: extractedRootURL, to: destinationURL)
        if let preservedTemplateURL {
            try? fm.moveItem(at: preservedTemplateURL, to: destinationURL.appendingPathComponent("template-prefix", isDirectory: true))
        }

        return (manifest: manifest, rootURL: destinationURL)
    }

    @discardableResult
    public func switchBottleEngine(bottleId: UUID, toEngineId: String) async throws -> BottleConfig {
        let registry = EngineRegistryActor(paths: paths)
        let (engine, engineRootURL) = try await registry.engine(id: toEngineId)

        let bottleService = BottleCloneService(paths: paths)
        var loaded = try bottleService.loadBottle(id: bottleId)
        loaded.config.engineId = toEngineId
        try bottleService.saveBottle(loaded.config)

        try stageEngineRuntimeDLLs(engine: engine, engineRootURL: engineRootURL, into: loaded.prefixURL)
        return loaded.config
    }

    private func stageEngineRuntimeDLLs(
        engine: EngineManifest,
        engineRootURL: URL,
        into prefixURL: URL
    ) throws {
        let fm = FileManager.default
        let resolved = engine.resolvedPaths(rootDirectory: engineRootURL)
        let system32URL = prefixURL.appendingPathComponent("drive_c/windows/system32", isDirectory: true)
        let syswow64URL = prefixURL.appendingPathComponent("drive_c/windows/syswow64", isDirectory: true)
        try fm.createDirectory(at: system32URL, withIntermediateDirectories: true)

        func syncBuiltinOrClear(_ src: URL?, to dst: URL) throws {
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            guard let src, fm.fileExists(atPath: src.path) else { return }
            try fm.copyItem(at: src, to: dst)
        }

        // Pre-stage FEX ARM64EC/WoW64 translators (or clear them when switching to x86_64 Rosetta)
        // so wineboot -u child services always match the active engine architecture.
        let winBuiltinArch = engine.translationProfile == .arm64ecFex ? "aarch64-windows" : "x86_64-windows"
        let winBuiltinDir = resolved.rootURL
            .appendingPathComponent("wine/lib/wine/\(winBuiltinArch)", isDirectory: true)

        try syncBuiltinOrClear(resolved.fexArm64ecDllURL, to: system32URL.appendingPathComponent("xtajit64.dll"))
        try syncBuiltinOrClear(resolved.fexWow64DllURL, to: system32URL.appendingPathComponent("xtajit.dll"))
        try syncBuiltinOrClear(
            winBuiltinDir.appendingPathComponent("libarm64ecfex.dll"),
            to: system32URL.appendingPathComponent("libarm64ecfex.dll")
        )
        try syncBuiltinOrClear(
            winBuiltinDir.appendingPathComponent("libwow64fex.dll"),
            to: system32URL.appendingPathComponent("libwow64fex.dll")
        )
        try syncBuiltinOrClear(
            winBuiltinDir.appendingPathComponent("winhttp.dll"),
            to: system32URL.appendingPathComponent("winhttp.dll")
        )
        if fm.fileExists(atPath: syswow64URL.path) {
            let winBuiltin32Dir = resolved.rootURL
                .appendingPathComponent("wine/lib/wine/i386-windows", isDirectory: true)
            try syncBuiltinOrClear(
                winBuiltin32Dir.appendingPathComponent("winhttp.dll"),
                to: syswow64URL.appendingPathComponent("winhttp.dll")
            )
        }

        if let dxmtDir = resolved.dxmtDllDirURL {
            let winemetalSub = engine.translationProfile == .arm64ecFex ? "aarch64-windows" : "x86_64-windows"
            try syncBuiltinOrClear(
                dxmtDir.appendingPathComponent("\(winemetalSub)/winemetal.dll"),
                to: system32URL.appendingPathComponent("winemetal.dll")
            )
            if fm.fileExists(atPath: syswow64URL.path) {
                try syncBuiltinOrClear(
                    dxmtDir.appendingPathComponent("i386-windows/winemetal.dll"),
                    to: syswow64URL.appendingPathComponent("winemetal.dll")
                )
            }
        }

        // Remove stale GStreamer builtin from earlier Wine builds if absent from target engine.
        let targetGstreamer = winBuiltinDir.appendingPathComponent("winegstreamer.dll")
        let prefixGstreamer = system32URL.appendingPathComponent("winegstreamer.dll")
        if fm.fileExists(atPath: prefixGstreamer.path), !fm.fileExists(atPath: targetGstreamer.path) {
            try? fm.removeItem(at: prefixGstreamer)
        }
    }

    private func extractArchive(at archiveURL: URL, into destinationURL: URL) throws {
        let lowerName = archiveURL.lastPathComponent.lowercased()
        let process = Process()
        if lowerName.hasSuffix(".tar.zst") || lowerName.hasSuffix(".tzst") {
            let zstdPath = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"]
                .first { FileManager.default.isExecutableFile(atPath: $0) }
            guard let zstdPath else {
                throw NotOverError.configurationInvalid(
                    reason: "zstd binary not found to extract \(archiveURL.lastPathComponent)"
                )
            }
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [
                "-c",
                "\"$1\" -dc \"$2\" | /usr/bin/tar -xf - -C \"$3\"",
                "sh",
                zstdPath,
                archiveURL.path,
                destinationURL.path
            ]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-xf", archiveURL.path, "-C", destinationURL.path]
        }

        let errPipe = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errText = String(
                data: errPipe.fileHandleForReading.readDataToEndOfFile(),
                encoding: .utf8
            )?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown tar error"
            throw NotOverError.configurationInvalid(
                reason: "Failed to extract engine archive \(archiveURL.lastPathComponent): \(errText)"
            )
        }
    }

    private func locateExtractedEngineRoot(in stagingURL: URL) throws -> URL {
        let fm = FileManager.default
        let directManifest = stagingURL.appendingPathComponent("manifest.json", isDirectory: false)
        if fm.fileExists(atPath: directManifest.path) {
            return stagingURL
        }

        let children = try fm.contentsOfDirectory(
            at: stagingURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir, fm.fileExists(atPath: child.appendingPathComponent("manifest.json").path) {
                return child
            }
        }

        throw NotOverError.configurationInvalid(
            reason: "Extracted engine archive does not contain manifest.json"
        )
    }
}
