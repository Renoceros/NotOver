import Foundation

public enum NotOverError: Error, LocalizedError, Sendable, Equatable {
    case invalidPEHeader(reason: String)
    case fileNotFound(path: String)
    case engineNotFound(engineId: String)
    case bottleNotFound(bottleId: UUID)
    case gameNotFound(gameId: UUID)
    case schemaMismatch(expected: String, actual: String)
    case pathEscapeDetected(path: String, allowedRoot: String)
    case clonefileFailed(source: String, destination: String, errnoCode: Int32)
    case missingRequiredEntitlement(binaryPath: String, entitlement: String)
    case signatureVerificationFailed(binaryPath: String, details: String)
    case processSpawnFailed(binaryPath: String, errnoCode: Int32)
    case kernelAntiCheatUnsupported(executableName: String, indicator: String)
    case configurationInvalid(reason: String)

    public var errorDescription: String? {
        switch self {
        case .invalidPEHeader(let reason):
            return "Invalid Windows PE executable: \(reason)"
        case .fileNotFound(let path):
            return "Required file or directory does not exist: \(path)"
        case .engineNotFound(let engineId):
            return "FOSS Engine Bundle '\(engineId)' is not installed."
        case .bottleNotFound(let bottleId):
            return "Bottle container '\(bottleId.uuidString)' was not found."
        case .gameNotFound(let gameId):
            return "Game profile '\(gameId.uuidString)' was not found."
        case .schemaMismatch(let expected, let actual):
            return "Manifest schema mismatch (expected \(expected), found \(actual))."
        case .pathEscapeDetected(let path, let allowedRoot):
            return "Blocked path traversal outside '\(allowedRoot)': \(path)"
        case .clonefileFailed(let source, let destination, let errnoCode):
            return "APFS clonefile(2) failed from '\(source)' to '\(destination)' (errno \(errnoCode))."
        case .missingRequiredEntitlement(let binaryPath, let entitlement):
            return "Runtime binary '\(binaryPath)' is missing required Mach-O entitlement '\(entitlement)'."
        case .signatureVerificationFailed(let binaryPath, let details):
            return "Code signature inspection failed for '\(binaryPath)': \(details)"
        case .processSpawnFailed(let binaryPath, let errnoCode):
            return "posix_spawn failed for '\(binaryPath)' (errno \(errnoCode))."
        case .kernelAntiCheatUnsupported(let executableName, let indicator):
            return "'\(executableName)' requires kernel-level anti-cheat (\(indicator)), which cannot run in user-space translation."
        case .configurationInvalid(let reason):
            return "Invalid NotOver configuration: \(reason)"
        }
    }
}
