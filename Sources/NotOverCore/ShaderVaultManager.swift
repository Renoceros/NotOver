import Foundation
import NotOverModels

public struct ShaderVaultManager: Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func prepareVaultEnvironment(
        gameKey: String,
        mesaVersion: String
    ) throws -> [String: String] {
        let safeGameKey = try Self.sanitizeSegment(gameKey, label: "gameKey")
        let safeMesaVersion = try Self.sanitizeSegment(mesaVersion, label: "mesaVersion")

        let dxmtDir = paths.shaderVaultDirURL
            .appendingPathComponent("dxmt", isDirectory: true)
            .appendingPathComponent(safeGameKey, isDirectory: true)
        let kosmicKrispDir = paths.shaderVaultDirURL
            .appendingPathComponent("kosmickrisp", isDirectory: true)
            .appendingPathComponent(safeMesaVersion, isDirectory: true)
        let dxvkDir = paths.shaderVaultDirURL
            .appendingPathComponent("dxvk", isDirectory: true)
            .appendingPathComponent(safeGameKey, isDirectory: true)
        let vkd3dDir = paths.shaderVaultDirURL
            .appendingPathComponent("vkd3d-proton", isDirectory: true)
            .appendingPathComponent(safeGameKey, isDirectory: true)

        let vaultDirectories = [dxmtDir, kosmicKrispDir, dxvkDir, vkd3dDir]
        let fm = FileManager.default
        for directory in vaultDirectories {
            try paths.validateContainment(candidateURL: directory, inside: paths.shaderVaultDirURL)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        return [
            "MESA_SHADER_CACHE_DIR": kosmicKrispDir.path,
            "DXVK_STATE_CACHE_PATH": dxvkDir.path,
            "VKD3D_SHADER_CACHE_PATH": vkd3dDir.path,
            "DXMT_SHADER_CACHE": "1",
            "DXMT_SHADER_CACHE_PATH": dxmtDir.path
        ]
    }

    public func totalSizeBytes() -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.shaderVaultDirURL.path),
              let enumerator = fm.enumerator(
                  at: paths.shaderVaultDirURL,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
              ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               vals.isRegularFile == true {
                total += Int64(vals.fileSize ?? 0)
            }
        }
        return total
    }

    public func purgeAll() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: paths.shaderVaultDirURL.path) {
            try fm.removeItem(at: paths.shaderVaultDirURL)
        }
        try fm.createDirectory(at: paths.shaderVaultDirURL, withIntermediateDirectories: true)
    }

    private static func sanitizeSegment(_ raw: String, label: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            throw NotOverError.configurationInvalid(reason: "ShaderVault \(label) must not be empty.")
        }
        guard !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.contains("..") else {
            throw NotOverError.pathEscapeDetected(path: raw, allowedRoot: "ShaderVault")
        }
        let sanitized = String(
            trimmed.unicodeScalars.map { scalar -> Character in
                if CharacterSet.alphanumerics.contains(scalar)
                    || scalar == "-"
                    || scalar == "_"
                    || scalar == "." {
                    return Character(scalar)
                }
                return "_"
            }
        )
        return sanitized
    }
}
