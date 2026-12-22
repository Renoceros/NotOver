import Foundation

public enum PEMachine: String, Codable, Sendable, CaseIterable, Equatable {
    case x86_64
    case i386
    case arm64
    case arm64ec
}

public enum PESubsystem: String, Codable, Sendable, CaseIterable, Equatable {
    case windowsGui = "windows_gui"
    case windowsCui = "windows_cui"
    case other
}

public enum GraphicsAPI: String, Codable, Sendable, CaseIterable, Equatable {
    case d3d8
    case d3d9
    case d3d10
    case d3d11
    case d3d12
    case dxgi
    case vulkan
    case opengl
    case gdiOnly = "gdi_only"
}

public enum RuntimeTag: String, Codable, Sendable, CaseIterable, Equatable {
    case steamworks32 = "steamworks_32"
    case steamworks64 = "steamworks_64"
    case unityMono = "unity_mono"
    case unityIl2cpp = "unity_il2cpp"
    case unrealEngine = "unreal_engine"
    case gamemaker
    case chromiumEmbedded = "chromium_embedded"
    case customNative = "custom_native"
    case xinput
    case dinput8
    case mfplatVideo = "mfplat_video"
    case steamstubDrm = "steamstub_drm"
    case protonSteamWrapper = "proton_steam_wrapper"
    case kernelAnticheatUnsupported = "kernel_anticheat_unsupported"
}

public struct PEMetadata: Codable, Sendable, Equatable {
    public var machine: PEMachine
    public var is64Bit: Bool
    public var subsystem: PESubsystem
    public var sectionAlignmentBytes: Int
    public var importedGraphicsApis: [GraphicsAPI]
    public var detectedRuntimeTags: [RuntimeTag]

    public init(
        machine: PEMachine,
        is64Bit: Bool,
        subsystem: PESubsystem,
        sectionAlignmentBytes: Int,
        importedGraphicsApis: [GraphicsAPI],
        detectedRuntimeTags: [RuntimeTag]
    ) {
        self.machine = machine
        self.is64Bit = is64Bit
        self.subsystem = subsystem
        self.sectionAlignmentBytes = sectionAlignmentBytes
        self.importedGraphicsApis = importedGraphicsApis
        self.detectedRuntimeTags = detectedRuntimeTags
    }
}

public enum GraphicsSelectionMode: String, Codable, Sendable, CaseIterable, Equatable {
    case autoFromPe = "auto_from_pe"
    case manualOverride = "manual_override"
}

public enum GraphicsBackend: String, Codable, Sendable, CaseIterable, Equatable {
    case dxmtD3d11 = "dxmt_d3d11"
    case dxvkD3d9 = "dxvk_d3d9"
    case d9mtD3d9 = "d9mt_d3d9"
    case vkd3dProtonD3d12 = "vkd3d_proton_d3d12"
    case winevulkanPassthrough = "winevulkan_passthrough"
    case zinkOpengl = "zink_opengl"
    case wined3dVulkan = "wined3d_vulkan"
    case gdiSoftware = "gdi_software"

    public var displayLabel: String {
        switch self {
        case .dxmtD3d11: return "DXMT (1-Hop D3D10/11 -> Metal 4)"
        case .dxvkD3d9: return "DXVK (D3D8/9 -> Vulkan -> Metal 4)"
        case .d9mtD3d9: return "D9MT (1-Hop D3D9 -> Metal)"
        case .vkd3dProtonD3d12: return "vkd3d-proton (D3D12 -> Vulkan 1.4 -> Metal 4)"
        case .winevulkanPassthrough: return "winevulkan (Native Vulkan 1.4)"
        case .zinkOpengl: return "Mesa Zink (OpenGL -> Vulkan 1.4)"
        case .wined3dVulkan: return "WineD3D (Vulkan Backend)"
        case .gdiSoftware: return "Win32 GDI / CoreGraphics 2D"
        }
    }
}

public enum VulkanICDChoice: String, Codable, Sendable, CaseIterable, Equatable {
    case kosmickrisp
    case moltenvkFallback = "moltenvk_fallback"
    case none
}

public struct GraphicsRoute: Codable, Sendable, Equatable {
    public var selectionMode: GraphicsSelectionMode
    public var backend: GraphicsBackend
    public var vulkanIcd: VulkanICDChoice
    public var metalHudEnabled: Bool
    public var metalFxSpatialScale: Double

    public init(
        selectionMode: GraphicsSelectionMode = .autoFromPe,
        backend: GraphicsBackend,
        vulkanIcd: VulkanICDChoice = .kosmickrisp,
        metalHudEnabled: Bool = false,
        metalFxSpatialScale: Double = 1.0
    ) {
        self.selectionMode = selectionMode
        self.backend = backend
        self.vulkanIcd = vulkanIcd
        self.metalHudEnabled = metalHudEnabled
        self.metalFxSpatialScale = metalFxSpatialScale
    }
}

public enum SteamIntegrationMode: String, Codable, Sendable, CaseIterable, Equatable {
    case none
    case appidFileOnly = "appid_file_only"
    case nativeMacosSteamShim = "native_macos_steam_shim"
}

public struct SteamIntegration: Codable, Sendable, Equatable {
    public var mode: SteamIntegrationMode
    public var steamAppId: Int?

    public init(mode: SteamIntegrationMode = .none, steamAppId: Int? = nil) {
        self.mode = mode
        self.steamAppId = steamAppId
    }
}

public enum CompatibilityVerdict: String, Codable, Sendable, CaseIterable, Equatable {
    case untested
    case crashes
    case bootsMenu = "boots_menu"
    case playableMinorIssues = "playable_minor_issues"
    case verifiedGold = "verified_gold"
}

public struct BenchmarkRecord: Codable, Sendable, Equatable {
    public var recordedAtUtc: String?
    public var coldLaunchMs: Int?
    public var steadyStateFps: Double?
    public var peakRssMb: Double?
    public var cleanShutdownVerified: Bool?
    public var status: CompatibilityVerdict?

    public init(
        recordedAtUtc: String? = nil,
        coldLaunchMs: Int? = nil,
        steadyStateFps: Double? = nil,
        peakRssMb: Double? = nil,
        cleanShutdownVerified: Bool? = nil,
        status: CompatibilityVerdict? = nil
    ) {
        self.recordedAtUtc = recordedAtUtc
        self.coldLaunchMs = coldLaunchMs
        self.steadyStateFps = steadyStateFps
        self.peakRssMb = peakRssMb
        self.cleanShutdownVerified = cleanShutdownVerified
        self.status = status
    }
}

public struct GameProfile: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = "1.0.0"

    public var schemaVersion: String
    public var gameId: UUID
    public var title: String
    public var bottleId: UUID
    public var executablePath: String
    public var workingDirectory: String?
    public var customIconPath: String?
    public var launchArguments: [String]?
    public var ladderRung: Int
    public var peMetadata: PEMetadata
    public var graphicsRoute: GraphicsRoute
    public var steamIntegration: SteamIntegration
    public var environmentOverrides: [String: String]?
    public var latestBenchmark: BenchmarkRecord?

    public var id: UUID { gameId }

    public init(
        schemaVersion: String = GameProfile.currentSchemaVersion,
        gameId: UUID = UUID(),
        title: String,
        bottleId: UUID,
        executablePath: String,
        workingDirectory: String? = nil,
        customIconPath: String? = nil,
        launchArguments: [String]? = [],
        ladderRung: Int = 1,
        peMetadata: PEMetadata,
        graphicsRoute: GraphicsRoute,
        steamIntegration: SteamIntegration = SteamIntegration(),
        environmentOverrides: [String: String]? = nil,
        latestBenchmark: BenchmarkRecord? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.gameId = gameId
        self.title = title
        self.bottleId = bottleId
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.customIconPath = customIconPath
        self.launchArguments = launchArguments
        self.ladderRung = ladderRung
        self.peMetadata = peMetadata
        self.graphicsRoute = graphicsRoute
        self.steamIntegration = steamIntegration
        self.environmentOverrides = environmentOverrides
        self.latestBenchmark = latestBenchmark
    }
}
