import Foundation
import NotOverModels

/// Inspected contents of an imported `.notover` archive or standalone `.notover.json` recipe.
public struct InspectedRecipePackage: Sendable {
    public let sourceURL: URL
    public let isArchive: Bool
    public let recipe: NotOverRecipe
    public let extractedIconData: Data?
    public let hasBundledPayload: Bool
    public let payloadEntries: [String]
}

/// Provisions, exports, and safely imports `.notover` portable archives and sidecar recipes.
public struct NotOverRecipeService: Sendable {
    public static let recipeFileName = "notover-recipe.json"
    public static let iconFileName = "icon.png"

    private let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    // MARK: - Synthesis & Sidecar Helpers

    public func synthesizeRecipe(
        from game: GameProfile,
        bottle: BottleConfig,
        acquisitionKind: RecipeAcquisitionKind,
        downloadHintUrl: String? = nil,
        installerFileName: String? = nil,
        installerArguments: [String]? = nil,
        preferInnoextract: Bool? = nil,
        supervisedChildProcessHints: [String]? = nil,
        notes: String? = nil,
        includeIcon: Bool = true
    ) -> NotOverRecipe {
        let exeURL = URL(fileURLWithPath: game.executablePath).standardizedFileURL
        let workDirURL = game.workingDirectory.map { URL(fileURLWithPath: $0).standardizedFileURL }
            ?? exeURL.deletingLastPathComponent()

        let relativeExe: String
        if exeURL.deletingLastPathComponent().path == workDirURL.path {
            relativeExe = exeURL.lastPathComponent
        } else {
            relativeExe = Self.relativePath(from: workDirURL, to: exeURL) ?? exeURL.lastPathComponent
        }

        let driveCRelative = Self.relativeToDriveC(executableURL: exeURL)

        let acquisition = RecipeAcquisitionSpec(
            kind: acquisitionKind,
            relativeExecutablePath: (acquisitionKind == .steamDepot) ? nil : relativeExe,
            relativeWorkingDirectory: ".",
            postInstallExecutableRelativePath: driveCRelative ?? relativeExe,
            installerFileName: installerFileName,
            installerArguments: installerArguments,
            preferInnoextract: preferInnoextract,
            steamAppId: game.steamIntegration.steamAppId,
            downloadHintUrl: downloadHintUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
                ? nil
                : downloadHintUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        let bottleTemplate = RecipeBottleTemplate(
            windowsVersion: bottle.windowsVersion,
            syncPrimitive: bottle.syncPrimitive,
            shaderVaultEnabled: bottle.shaderVaultEnabled,
            preferredEngineId: bottle.engineId,
            displayConfig: bottle.displayConfig,
            requiredVerbs: bottle.installedVerbs,
            environmentOverrides: bottle.environmentOverrides.isEmpty ? nil : bottle.environmentOverrides
        )

        let launchConfig = RecipeLaunchConfig(
            graphicsRoute: game.graphicsRoute,
            launchArguments: game.launchArguments ?? [],
            runtimeTags: game.peMetadata.detectedRuntimeTags,
            importedGraphicsApis: game.peMetadata.importedGraphicsApis,
            environmentOverrides: game.environmentOverrides,
            supervisedChildProcessHints: supervisedChildProcessHints?.isEmpty == true ? nil : supervisedChildProcessHints
        )

        return NotOverRecipe(
            title: game.title,
            ladderRung: game.ladderRung,
            acquisition: acquisition,
            bottleTemplate: bottleTemplate,
            launchConfig: launchConfig,
            iconFileName: includeIcon ? Self.iconFileName : nil,
            notes: notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : notes
        )
    }

    public func sidecarURL(nextTo executableURL: URL) -> URL {
        executableURL.deletingLastPathComponent()
            .appendingPathComponent(Self.recipeFileName, isDirectory: false)
    }

    public func detectSidecarRecipe(near executableURL: URL) -> NotOverRecipe? {
        let dir = executableURL.deletingLastPathComponent()
        let stem = executableURL.deletingPathExtension().lastPathComponent
        let candidates = [
            dir.appendingPathComponent(Self.recipeFileName, isDirectory: false),
            dir.appendingPathComponent("\(stem).notover.json", isDirectory: false)
        ]

        let decoder = JSONDecoder()
        for candidate in candidates where FileManager.default.fileExists(atPath: candidate.path) {
            if let data = try? Data(contentsOf: candidate),
               let recipe = try? decoder.decode(NotOverRecipe.self, from: data) {
                return recipe
            }
        }
        return nil
    }

    // MARK: - Export JSON & .notover Archive

    public func encodeRecipe(_ recipe: NotOverRecipe) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(recipe)
    }

    public func exportRecipeJSON(_ recipe: NotOverRecipe, to destinationURL: URL) throws {
        let data = try encodeRecipe(recipe)
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: destinationURL, options: .atomic)
    }

    public func exportNotOverArchive(
        recipe: NotOverRecipe,
        iconPNGData: Data?,
        payloadSourceURL: URL?,
        to archiveURL: URL
    ) throws {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory
            .appendingPathComponent("notover-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        var finalizedRecipe = recipe
        if iconPNGData != nil {
            finalizedRecipe.iconFileName = Self.iconFileName
            try iconPNGData?.write(
                to: stagingDir.appendingPathComponent(Self.iconFileName, isDirectory: false),
                options: .atomic
            )
        } else {
            finalizedRecipe.iconFileName = nil
        }

        try exportRecipeJSON(
            finalizedRecipe,
            to: stagingDir.appendingPathComponent(Self.recipeFileName, isDirectory: false)
        )

        if let payloadSourceURL {
            let cleanSource = payloadSourceURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: cleanSource.path, isDirectory: &isDir) else {
                throw NotOverError.fileNotFound(path: cleanSource.path)
            }

            let payloadDir = stagingDir.appendingPathComponent("payload", isDirectory: true)
            try fm.createDirectory(at: payloadDir, withIntermediateDirectories: true)

            if isDir.boolValue {
                let contents = try fm.contentsOfDirectory(
                    at: cleanSource,
                    includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: []
                )
                for item in contents {
                    if Self.isUnsafeSymlink(at: item, allowedRoot: cleanSource) {
                        continue
                    }
                    try fm.copyItem(
                        at: item,
                        to: payloadDir.appendingPathComponent(item.lastPathComponent, isDirectory: false)
                    )
                }
            } else {
                try fm.copyItem(
                    at: cleanSource,
                    to: payloadDir.appendingPathComponent(cleanSource.lastPathComponent, isDirectory: false)
                )
            }
        }

        if fm.fileExists(atPath: archiveURL.path) {
            try fm.removeItem(at: archiveURL)
        }
        try fm.createDirectory(
            at: archiveURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let (exitCode, stderr) = try runSystemTool(
            executablePath: "/usr/bin/ditto",
            arguments: ["-c", "-k", "--norsrc", stagingDir.path, archiveURL.path]
        )
        guard exitCode == 0 else {
            throw NotOverError.configurationInvalid(
                reason: "ditto failed creating '\(archiveURL.lastPathComponent)' (exit \(exitCode)): \(stderr)"
            )
        }
    }

    // MARK: - Inspect & Extract .notover / Recipe JSON

    public func inspectImportedFile(at url: URL) throws -> InspectedRecipePackage {
        let cleanURL = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: cleanURL.path) else {
            throw NotOverError.fileNotFound(path: cleanURL.path)
        }

        if cleanURL.pathExtension.lowercased() == "json" {
            let data = try Data(contentsOf: cleanURL)
            let recipe = try decodeRecipe(data: data, sourcePath: cleanURL.path)
            let siblingIconURL = recipe.iconFileName.map {
                cleanURL.deletingLastPathComponent().appendingPathComponent($0, isDirectory: false)
            }
            let iconData = siblingIconURL.flatMap { try? Data(contentsOf: $0) }
            return InspectedRecipePackage(
                sourceURL: cleanURL,
                isArchive: false,
                recipe: recipe,
                extractedIconData: iconData,
                hasBundledPayload: false,
                payloadEntries: []
            )
        }

        let entries = try listSafeZipEntries(archiveURL: cleanURL)
        guard entries.contains(Self.recipeFileName) else {
            throw NotOverError.configurationInvalid(
                reason: "Archive '\(cleanURL.lastPathComponent)' does not contain \(Self.recipeFileName)."
            )
        }

        let recipeData = try readZipEntry(entry: Self.recipeFileName, archiveURL: cleanURL)
        let recipe = try decodeRecipe(data: recipeData, sourcePath: cleanURL.path)

        var iconData: Data?
        if let iconName = recipe.iconFileName, entries.contains(iconName) {
            iconData = try? readZipEntry(entry: iconName, archiveURL: cleanURL)
        } else if entries.contains(Self.iconFileName) {
            iconData = try? readZipEntry(entry: Self.iconFileName, archiveURL: cleanURL)
        }

        let payloadEntries = entries.filter { $0.hasPrefix("payload/") && $0 != "payload/" }
        return InspectedRecipePackage(
            sourceURL: cleanURL,
            isArchive: true,
            recipe: recipe,
            extractedIconData: iconData,
            hasBundledPayload: !payloadEntries.isEmpty,
            payloadEntries: payloadEntries
        )
    }

    public func extractPayload(from archiveURL: URL, into destinationDirectoryURL: URL) throws {
        let fm = FileManager.default
        _ = try listSafeZipEntries(archiveURL: archiveURL)

        let stagingDir = fm.temporaryDirectory
            .appendingPathComponent("notover-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let (exitCode, stderr) = try runSystemTool(
            executablePath: "/usr/bin/ditto",
            arguments: ["-x", "-k", archiveURL.path, stagingDir.path]
        )
        guard exitCode == 0 else {
            throw NotOverError.configurationInvalid(
                reason: "ditto failed extracting '\(archiveURL.lastPathComponent)' (exit \(exitCode)): \(stderr)"
            )
        }

        let extractedPayload = stagingDir.appendingPathComponent("payload", isDirectory: true)
        guard fm.fileExists(atPath: extractedPayload.path) else {
            throw NotOverError.configurationInvalid(reason: "Archive contains no payload directory.")
        }

        try fm.createDirectory(at: destinationDirectoryURL, withIntermediateDirectories: true)
        let items = try fm.contentsOfDirectory(at: extractedPayload, includingPropertiesForKeys: nil)
        for item in items {
            let destItem = destinationDirectoryURL.appendingPathComponent(item.lastPathComponent, isDirectory: false)
            try paths.validateContainment(candidateURL: destItem, inside: destinationDirectoryURL)
            if Self.isUnsafeSymlink(at: item, allowedRoot: extractedPayload) {
                throw NotOverError.pathEscapeDetected(path: item.path, allowedRoot: extractedPayload.path)
            }
            if fm.fileExists(atPath: destItem.path) {
                try fm.removeItem(at: destItem)
            }
            try fm.moveItem(at: item, to: destItem)
        }
    }

    public func persistCustomIcon(_ data: Data, for gameId: UUID, fileExtension: String = "png") throws -> URL {
        let fm = FileManager.default
        let profileDir = paths.profilesDirURL.appendingPathComponent(gameId.uuidString, isDirectory: true)
        try paths.validateContainment(candidateURL: profileDir, inside: paths.profilesDirURL)
        try fm.createDirectory(at: profileDir, withIntermediateDirectories: true)

        let cleanExt = fileExtension.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let ext = cleanExt.isEmpty ? "png" : cleanExt.lowercased()
        let dest = profileDir.appendingPathComponent("custom-icon.\(ext)", isDirectory: false)
        try data.write(to: dest, options: .atomic)
        return dest
    }

    // MARK: - Helpers

    private func decodeRecipe(data: Data, sourcePath: String) throws -> NotOverRecipe {
        do {
            return try JSONDecoder().decode(NotOverRecipe.self, from: data)
        } catch {
            throw NotOverError.configurationInvalid(
                reason: "Failed decoding \(Self.recipeFileName) from '\(sourcePath)': \(error.localizedDescription)"
            )
        }
    }

    private func listSafeZipEntries(archiveURL: URL) throws -> [String] {
        let (exitCode, stdout, stderr) = try runSystemToolWithStdout(
            executablePath: "/usr/bin/unzip",
            arguments: ["-Z1", archiveURL.path]
        )
        guard exitCode == 0 else {
            throw NotOverError.configurationInvalid(
                reason: "unzip -Z1 failed for '\(archiveURL.lastPathComponent)' (exit \(exitCode)): \(stderr)"
            )
        }

        let entries = stdout
            .split(whereSeparator: \.isNewline)
            .map(String.init)

        for entry in entries {
            if entry.hasPrefix("/") || entry.contains("\\") {
                throw NotOverError.pathEscapeDetected(path: entry, allowedRoot: archiveURL.lastPathComponent)
            }
            let components = entry.split(separator: "/")
            if components.contains("..") {
                throw NotOverError.pathEscapeDetected(path: entry, allowedRoot: archiveURL.lastPathComponent)
            }
        }
        return entries
    }

    private func readZipEntry(entry: String, archiveURL: URL) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", archiveURL.path, entry]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NotOverError.configurationInvalid(
                reason: "Failed reading '\(entry)' from '\(archiveURL.lastPathComponent)': \(errText)"
            )
        }
        return data
    }

    private func runSystemTool(executablePath: String, arguments: [String]) throws -> (Int32, String) {
        let (code, _, stderr) = try runSystemToolWithStdout(executablePath: executablePath, arguments: arguments)
        return (code, stderr)
    }

    private func runSystemToolWithStdout(executablePath: String, arguments: [String]) throws -> (Int32, String, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }

    public static func sanitizedFolderName(from title: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let parts = title.components(separatedBy: invalid).filter { !$0.isEmpty }
        let joined = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "NotOverGame" : joined
    }

    private static func relativePath(from baseURL: URL, to targetURL: URL) -> String? {
        let basePrefix = baseURL.path.hasSuffix("/") ? baseURL.path : baseURL.path + "/"
        guard targetURL.path.hasPrefix(basePrefix) else { return nil }
        return String(targetURL.path.dropFirst(basePrefix.count))
    }

    private static func relativeToDriveC(executableURL: URL) -> String? {
        let marker = "/drive_c/"
        let path = executableURL.path
        guard let range = path.range(of: marker) else { return nil }
        return String(path[range.upperBound...])
    }

    private static func isUnsafeSymlink(at url: URL, allowedRoot: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.type] as? FileAttributeType) == .typeSymbolicLink else {
            return false
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPath = allowedRoot.resolvingSymlinksInPath().standardizedFileURL.path
        return !(resolved == rootPath || resolved.hasPrefix(rootPath + "/"))
    }
}
