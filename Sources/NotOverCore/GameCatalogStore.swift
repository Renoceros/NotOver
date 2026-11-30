import Foundation
import NotOverModels

public actor GameCatalogStore {
    public nonisolated let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func listGames() throws -> [GameProfile] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.profilesDirURL.path) else {
            return []
        }

        let entries = try fm.contentsOfDirectory(
            at: paths.profilesDirURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        let decoder = JSONDecoder()
        var profilesById: [UUID: GameProfile] = [:]

        for entryURL in entries {
            try paths.validateContainment(candidateURL: entryURL, inside: paths.profilesDirURL)

            let isDir = (try? entryURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let jsonURL: URL
            if isDir {
                jsonURL = entryURL.appendingPathComponent("game.json", isDirectory: false)
                guard fm.fileExists(atPath: jsonURL.path) else { continue }
            } else if entryURL.pathExtension.lowercased() == "json" {
                jsonURL = entryURL
            } else {
                continue
            }

            let data = try Data(contentsOf: jsonURL)
            let profile = try decoder.decode(GameProfile.self, from: data)
            guard profile.schemaVersion == GameProfile.currentSchemaVersion else {
                throw NotOverError.schemaMismatch(
                    expected: GameProfile.currentSchemaVersion,
                    actual: profile.schemaVersion
                )
            }
            profilesById[profile.gameId] = profile
        }

        return profilesById.values.sorted { lhs, rhs in
            if lhs.ladderRung != rhs.ladderRung {
                return lhs.ladderRung < rhs.ladderRung
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.gameId.uuidString < rhs.gameId.uuidString
        }
    }

    public func loadGame(id: UUID) throws -> GameProfile {
        let fm = FileManager.default
        let dirGameURL = paths.profilesDirURL
            .appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent("game.json", isDirectory: false)
        let flatGameURL = paths.profilesDirURL
            .appendingPathComponent("\(id.uuidString).json", isDirectory: false)

        try paths.validateContainment(candidateURL: dirGameURL, inside: paths.profilesDirURL)
        try paths.validateContainment(candidateURL: flatGameURL, inside: paths.profilesDirURL)

        let targetURL: URL
        if fm.fileExists(atPath: dirGameURL.path) {
            targetURL = dirGameURL
        } else if fm.fileExists(atPath: flatGameURL.path) {
            targetURL = flatGameURL
        } else {
            throw NotOverError.gameNotFound(gameId: id)
        }

        let data = try Data(contentsOf: targetURL)
        let profile = try JSONDecoder().decode(GameProfile.self, from: data)
        guard profile.schemaVersion == GameProfile.currentSchemaVersion else {
            throw NotOverError.schemaMismatch(
                expected: GameProfile.currentSchemaVersion,
                actual: profile.schemaVersion
            )
        }
        return profile
    }

    public func saveGame(_ profile: GameProfile) throws {
        guard profile.schemaVersion == GameProfile.currentSchemaVersion else {
            throw NotOverError.schemaMismatch(
                expected: GameProfile.currentSchemaVersion,
                actual: profile.schemaVersion
            )
        }

        let fm = FileManager.default
        let gameDirURL = paths.profilesDirURL.appendingPathComponent(profile.gameId.uuidString, isDirectory: true)
        try paths.validateContainment(candidateURL: gameDirURL, inside: paths.profilesDirURL)
        try fm.createDirectory(at: gameDirURL, withIntermediateDirectories: true)

        let gameFileURL = gameDirURL.appendingPathComponent("game.json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profile)
        try data.write(to: gameFileURL, options: [.atomic])

        // Clean up legacy flat file if one existed alongside the canonical directory entry.
        let flatGameURL = paths.profilesDirURL.appendingPathComponent("\(profile.gameId.uuidString).json", isDirectory: false)
        if fm.fileExists(atPath: flatGameURL.path) {
            try? fm.removeItem(at: flatGameURL)
        }
    }

    public func deleteGame(id: UUID) throws {
        let fm = FileManager.default
        let gameDirURL = paths.profilesDirURL.appendingPathComponent(id.uuidString, isDirectory: true)
        let flatGameURL = paths.profilesDirURL.appendingPathComponent("\(id.uuidString).json", isDirectory: false)

        try paths.validateContainment(candidateURL: gameDirURL, inside: paths.profilesDirURL)
        try paths.validateContainment(candidateURL: flatGameURL, inside: paths.profilesDirURL)

        var removedAny = false
        if (try? fm.attributesOfItem(atPath: gameDirURL.path)) != nil {
            try fm.removeItem(at: gameDirURL)
            removedAny = true
        }
        if (try? fm.attributesOfItem(atPath: flatGameURL.path)) != nil {
            try fm.removeItem(at: flatGameURL)
            removedAny = true
        }

        guard removedAny else {
            throw NotOverError.gameNotFound(gameId: id)
        }
    }
}
