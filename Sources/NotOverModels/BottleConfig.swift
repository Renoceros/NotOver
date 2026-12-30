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

public enum DisplayMonitorPreference: String, Codable, Sendable, CaseIterable, Equatable {
    case followLaunchMonitor = "follow_launch_monitor"
    case macosPrimary = "macos_primary"
    case specific = "specific"

    public var displayLabel: String {
        switch self {
        case .followLaunchMonitor: return "Follow Window / Cursor"
        case .macosPrimary: return "macOS Primary Display"
        case .specific: return "Specific Display"
        }
    }
}

public struct BottleQoLConfig: Codable, Sendable, Equatable {
    public var mouseSensitivity: Double
    public var mouseSensitivityCapturedOnly: Bool
    public var disableMouseAcceleration: Bool
    public var allowWindowDraggingAcrossMonitors: Bool
    public var preventFloatingWhenInactive: Bool
    public var displayMonitorPreference: DisplayMonitorPreference
    public var preferredDisplayId: UInt32?
    public var captureDisplaysForFullscreen: Bool
    public var allowVerticalSync: Bool
    public var preferredMaxFps: Int?
    public var forceSdr: Bool
    public var macKeyboardShortcuts: Bool
    public var keepDisplayAwake: Bool

    public var clampedMouseSensitivity: Double {
        min(3.0, max(0.2, mouseSensitivity))
    }

    public init(
        mouseSensitivity: Double = 1.0,
        mouseSensitivityCapturedOnly: Bool = true,
        disableMouseAcceleration: Bool = false,
        allowWindowDraggingAcrossMonitors: Bool = true,
        preventFloatingWhenInactive: Bool = true,
        displayMonitorPreference: DisplayMonitorPreference = .followLaunchMonitor,
        preferredDisplayId: UInt32? = nil,
        captureDisplaysForFullscreen: Bool = false,
        allowVerticalSync: Bool = true,
        preferredMaxFps: Int? = nil,
        forceSdr: Bool = false,
        macKeyboardShortcuts: Bool = false,
        keepDisplayAwake: Bool = true
    ) {
        self.mouseSensitivity = mouseSensitivity
        self.mouseSensitivityCapturedOnly = mouseSensitivityCapturedOnly
        self.disableMouseAcceleration = disableMouseAcceleration
        self.allowWindowDraggingAcrossMonitors = allowWindowDraggingAcrossMonitors
        self.preventFloatingWhenInactive = preventFloatingWhenInactive
        self.displayMonitorPreference = displayMonitorPreference
        self.preferredDisplayId = preferredDisplayId
        self.captureDisplaysForFullscreen = captureDisplaysForFullscreen
        self.allowVerticalSync = allowVerticalSync
        self.preferredMaxFps = preferredMaxFps
        self.forceSdr = forceSdr
        self.macKeyboardShortcuts = macKeyboardShortcuts
        self.keepDisplayAwake = keepDisplayAwake
    }

    private enum CodingKeys: String, CodingKey {
        case mouseSensitivity
        case mouseSensitivityCapturedOnly
        case disableMouseAcceleration
        case allowWindowDraggingAcrossMonitors
        case preventFloatingWhenInactive
        case displayMonitorPreference
        case preferredDisplayId
        case captureDisplaysForFullscreen
        case allowVerticalSync
        case preferredMaxFps
        case forceSdr
        case macKeyboardShortcuts
        case keepDisplayAwake
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mouseSensitivity = try c.decodeIfPresent(Double.self, forKey: .mouseSensitivity) ?? 1.0
        self.mouseSensitivityCapturedOnly = try c.decodeIfPresent(Bool.self, forKey: .mouseSensitivityCapturedOnly) ?? true
        self.disableMouseAcceleration = try c.decodeIfPresent(Bool.self, forKey: .disableMouseAcceleration) ?? false
        self.allowWindowDraggingAcrossMonitors = try c.decodeIfPresent(Bool.self, forKey: .allowWindowDraggingAcrossMonitors) ?? true
        self.preventFloatingWhenInactive = try c.decodeIfPresent(Bool.self, forKey: .preventFloatingWhenInactive) ?? true
        self.displayMonitorPreference = try c.decodeIfPresent(DisplayMonitorPreference.self, forKey: .displayMonitorPreference) ?? .followLaunchMonitor
        self.preferredDisplayId = try c.decodeIfPresent(UInt32.self, forKey: .preferredDisplayId)
        self.captureDisplaysForFullscreen = try c.decodeIfPresent(Bool.self, forKey: .captureDisplaysForFullscreen) ?? false
        self.allowVerticalSync = try c.decodeIfPresent(Bool.self, forKey: .allowVerticalSync) ?? true
        self.preferredMaxFps = try c.decodeIfPresent(Int.self, forKey: .preferredMaxFps)
        self.forceSdr = try c.decodeIfPresent(Bool.self, forKey: .forceSdr) ?? false
        self.macKeyboardShortcuts = try c.decodeIfPresent(Bool.self, forKey: .macKeyboardShortcuts) ?? false
        self.keepDisplayAwake = try c.decodeIfPresent(Bool.self, forKey: .keepDisplayAwake) ?? true
    }

    /// Returns true if registry-backed Wine settings changed relative to `other`.
    public func registryKeysDiffer(from other: BottleQoLConfig) -> Bool {
        mouseSensitivity != other.mouseSensitivity
            || mouseSensitivityCapturedOnly != other.mouseSensitivityCapturedOnly
            || disableMouseAcceleration != other.disableMouseAcceleration
            || allowWindowDraggingAcrossMonitors != other.allowWindowDraggingAcrossMonitors
            || preventFloatingWhenInactive != other.preventFloatingWhenInactive
            || displayMonitorPreference != other.displayMonitorPreference
            || preferredDisplayId != other.preferredDisplayId
            || captureDisplaysForFullscreen != other.captureDisplaysForFullscreen
            || allowVerticalSync != other.allowVerticalSync
            || macKeyboardShortcuts != other.macKeyboardShortcuts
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
    public var qolConfig: BottleQoLConfig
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
        qolConfig: BottleQoLConfig = BottleQoLConfig(),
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
        self.qolConfig = qolConfig
        self.shaderVaultEnabled = shaderVaultEnabled
        self.installedVerbs = installedVerbs
        self.driveMappings = driveMappings
        self.environmentOverrides = environmentOverrides
        self.installerRecord = installerRecord
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case bottleId
        case displayName
        case createdAtUtc
        case updatedAtUtc
        case engineId
        case clonedFromTemplateSha256
        case windowsVersion
        case syncPrimitive
        case displayConfig
        case qolConfig
        case shaderVaultEnabled
        case installedVerbs
        case driveMappings
        case environmentOverrides
        case installerRecord
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(String.self, forKey: .schemaVersion) ?? BottleConfig.currentSchemaVersion
        self.bottleId = try c.decode(UUID.self, forKey: .bottleId)
        self.displayName = try c.decode(String.self, forKey: .displayName)
        self.createdAtUtc = try c.decode(String.self, forKey: .createdAtUtc)
        self.updatedAtUtc = try c.decode(String.self, forKey: .updatedAtUtc)
        self.engineId = try c.decode(String.self, forKey: .engineId)
        self.clonedFromTemplateSha256 = try c.decodeIfPresent(String.self, forKey: .clonedFromTemplateSha256)
        self.windowsVersion = try c.decodeIfPresent(WindowsVersion.self, forKey: .windowsVersion) ?? .win10
        self.syncPrimitive = try c.decodeIfPresent(SyncPrimitive.self, forKey: .syncPrimitive) ?? .msync
        self.displayConfig = try c.decodeIfPresent(BottleDisplayConfig.self, forKey: .displayConfig) ?? BottleDisplayConfig()
        self.qolConfig = try c.decodeIfPresent(BottleQoLConfig.self, forKey: .qolConfig) ?? BottleQoLConfig()
        self.shaderVaultEnabled = try c.decodeIfPresent(Bool.self, forKey: .shaderVaultEnabled) ?? true
        self.installedVerbs = try c.decodeIfPresent([String].self, forKey: .installedVerbs) ?? []
        self.driveMappings = try c.decodeIfPresent([String: String].self, forKey: .driveMappings)
        self.environmentOverrides = try c.decodeIfPresent([String: String].self, forKey: .environmentOverrides) ?? [:]
        self.installerRecord = try c.decodeIfPresent(BottleInstallerRecord.self, forKey: .installerRecord)
    }
}
