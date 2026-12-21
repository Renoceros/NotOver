import Foundation

public enum WindowsVersion: String, Codable, Sendable, CaseIterable, Equatable {
    case win11
    case win10
    case win7
}

public enum SyncPrimitive: String, Codable, Sendable, CaseIterable, Equatable {
    case msync
    case esync
    case server
}

public struct VirtualDesktopSpec: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var width: Int?
    public var height: Int?

    public init(enabled: Bool = false, width: Int? = nil, height: Int? = nil) {
        self.enabled = enabled
        self.width = width
        self.height = height
    }
}

public struct BottleDisplayConfig: Codable, Sendable, Equatable {
    public var retinaMode: Bool
    public var dpi: Int
    public var virtualDesktop: VirtualDesktopSpec

    public init(
        retinaMode: Bool = true,
        dpi: Int = 96,
        virtualDesktop: VirtualDesktopSpec = VirtualDesktopSpec()
    ) {
        self.retinaMode = retinaMode
        self.dpi = dpi
        self.virtualDesktop = virtualDesktop
    }
}

public struct BottleInstallerRecord: Codable, Sendable, Equatable {
    public var installerPath: String
    public var installerFileName: String
    public var installerArguments: [String]?
    public var usedInnoextract: Bool
    public var recordedAtUtc: String

    public init(
        installerPath: String,
        installerFileName: String,
        installerArguments: [String]? = nil,
        usedInnoextract: Bool = false,
        recordedAtUtc: String = ISO8601DateFormatter().string(from: Date())
    ) {
        self.installerPath = installerPath
        self.installerFileName = installerFileName
        self.installerArguments = installerArguments
        self.usedInnoextract = usedInnoextract
        self.recordedAtUtc = recordedAtUtc
    }
}

public struct BottleConfig: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = "1.0.0"

    public var schemaVersion: String
    public var bottleId: UUID
    public var displayName: String
    public var createdAtUtc: String
    public var updatedAtUtc: String
    public var engineId: String
    public var clonedFromTemplateSha256: String?
    public var windowsVersion: WindowsVersion
    public var syncPrimitive: SyncPrimitive
    public var displayConfig: BottleDisplayConfig
    public var shaderVaultEnabled: Bool
    public var installedVerbs: [String]
    public var driveMappings: [String: String]?
    public var environmentOverrides: [String: String]
    public var installerRecord: BottleInstallerRecord?

    public var id: UUID { bottleId }

    public init(
        schemaVersion: String = BottleConfig.currentSchemaVersion,
        bottleId: UUID = UUID(),
        displayName: String,
        createdAtUtc: String = ISO8601DateFormatter().string(from: Date()),
        updatedAtUtc: String = ISO8601DateFormatter().string(from: Date()),
        engineId: String,
        clonedFromTemplateSha256: String? = nil,
        windowsVersion: WindowsVersion = .win10,
        syncPrimitive: SyncPrimitive = .msync,
        displayConfig: BottleDisplayConfig = BottleDisplayConfig(),
        shaderVaultEnabled: Bool = true,
        installedVerbs: [String] = [],
        driveMappings: [String: String]? = nil,
        environmentOverrides: [String: String] = [:],
        installerRecord: BottleInstallerRecord? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.bottleId = bottleId
        self.displayName = displayName
        self.createdAtUtc = createdAtUtc
        self.updatedAtUtc = updatedAtUtc
        self.engineId = engineId
        self.clonedFromTemplateSha256 = clonedFromTemplateSha256
        self.windowsVersion = windowsVersion
        self.syncPrimitive = syncPrimitive
        self.displayConfig = displayConfig
        self.shaderVaultEnabled = shaderVaultEnabled
        self.installedVerbs = installedVerbs
        self.driveMappings = driveMappings
        self.environmentOverrides = environmentOverrides
        self.installerRecord = installerRecord
    }
}
