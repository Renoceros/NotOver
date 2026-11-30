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
            "DXMT_SHADER_CACHE_DIR": dxmtDir.path
        ]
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
