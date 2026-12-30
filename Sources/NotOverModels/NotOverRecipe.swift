import Foundation

public enum RecipeAcquisitionKind: String, Codable, Sendable, CaseIterable, Equatable {
    case bundledFiles = "bundled_files"
    case installerRequired = "installer_required"
    case steamDepot = "steam_depot"
    case externalExecutable = "external_executable"

    public var displayLabel: String {
        switch self {
        case .bundledFiles: return "Bundled Game Files (.notover Archive)"
        case .installerRequired: return "Installer Setup (Bundled or External .exe/.msi)"
        case .steamDepot: return "Steam Depot Download (QR Login)"
        case .externalExecutable: return "External .exe / Launcher (Sidecar / Recipe)"
        }
    }
}

public struct RecipeInstallerStep: Codable, Sendable, Equatable, Identifiable {
    public var fileName: String
    public var arguments: [String]?
    public var preferInnoextract: Bool?

    public var id: String { fileName }

    public init(
        fileName: String,
        arguments: [String]? = nil,
        preferInnoextract: Bool? = nil
    ) {
        self.fileName = fileName
        self.arguments = arguments
        self.preferInnoextract = preferInnoextract
    }
}

public struct RecipeAcquisitionSpec: Codable, Sendable, Equatable {
    public var kind: RecipeAcquisitionKind
    public var relativeExecutablePath: String?
    public var relativeWorkingDirectory: String?
    public var postInstallExecutableRelativePath: String?
    public var installerFileName: String?
    public var installerArguments: [String]?
    public var preferInnoextract: Bool?
    public var installerSteps: [RecipeInstallerStep]?
    public var steamAppId: Int?
    public var downloadHintUrl: String?

    public var resolvedInstallerSteps: [RecipeInstallerStep] {
        if let installerSteps, !installerSteps.isEmpty {
            return installerSteps
        }
        if let installerFileName, !installerFileName.isEmpty {
            return [
                RecipeInstallerStep(
                    fileName: installerFileName,
                    arguments: installerArguments,
                    preferInnoextract: preferInnoextract
                )
            ]
        }
        return []
    }

    public init(
        kind: RecipeAcquisitionKind,
        relativeExecutablePath: String? = nil,
        relativeWorkingDirectory: String? = nil,
        postInstallExecutableRelativePath: String? = nil,
        installerFileName: String? = nil,
        installerArguments: [String]? = nil,
        preferInnoextract: Bool? = nil,
        installerSteps: [RecipeInstallerStep]? = nil,
        steamAppId: Int? = nil,
        downloadHintUrl: String? = nil
    ) {
        self.kind = kind
        self.relativeExecutablePath = relativeExecutablePath
        self.relativeWorkingDirectory = relativeWorkingDirectory
        self.postInstallExecutableRelativePath = postInstallExecutableRelativePath
        self.installerFileName = installerFileName ?? installerSteps?.first?.fileName
        self.installerArguments = installerArguments ?? installerSteps?.first?.arguments
        self.preferInnoextract = preferInnoextract ?? installerSteps?.first?.preferInnoextract
        self.installerSteps = installerSteps
        self.steamAppId = steamAppId
        self.downloadHintUrl = downloadHintUrl
    }
}

public struct RecipeBottleTemplate: Codable, Sendable, Equatable {
    public var windowsVersion: WindowsVersion
    public var syncPrimitive: SyncPrimitive
    public var shaderVaultEnabled: Bool
    public var preferredEngineId: String?
    public var displayConfig: BottleDisplayConfig
    public var qolConfig: BottleQoLConfig?
    public var requiredVerbs: [String]
    public var environmentOverrides: [String: String]?

    public init(
        windowsVersion: WindowsVersion = .win10,
        syncPrimitive: SyncPrimitive = .msync,
        shaderVaultEnabled: Bool = true,
        preferredEngineId: String? = nil,
        displayConfig: BottleDisplayConfig = BottleDisplayConfig(),
        qolConfig: BottleQoLConfig? = nil,
        requiredVerbs: [String] = [],
        environmentOverrides: [String: String]? = nil
    ) {
        self.windowsVersion = windowsVersion
        self.syncPrimitive = syncPrimitive
        self.shaderVaultEnabled = shaderVaultEnabled
        self.preferredEngineId = preferredEngineId
        self.displayConfig = displayConfig
        self.qolConfig = qolConfig
        self.requiredVerbs = requiredVerbs
        self.environmentOverrides = environmentOverrides
    }
}

public struct RecipeLaunchConfig: Codable, Sendable, Equatable {
    public var graphicsRoute: GraphicsRoute
    public var launchArguments: [String]
    public var runtimeTags: [RuntimeTag]
    public var importedGraphicsApis: [GraphicsAPI]
    public var environmentOverrides: [String: String]?
    public var supervisedChildProcessHints: [String]?

    public init(
        graphicsRoute: GraphicsRoute,
        launchArguments: [String] = [],
        runtimeTags: [RuntimeTag] = [],
        importedGraphicsApis: [GraphicsAPI] = [],
        environmentOverrides: [String: String]? = nil,
        supervisedChildProcessHints: [String]? = nil
    ) {
        self.graphicsRoute = graphicsRoute
        self.launchArguments = launchArguments
        self.runtimeTags = runtimeTags
        self.importedGraphicsApis = importedGraphicsApis
        self.environmentOverrides = environmentOverrides
        self.supervisedChildProcessHints = supervisedChildProcessHints
    }
}

/// Shareable NotOver configuration recipe and optional .notover bundle manifest.
public struct NotOverRecipe: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = "1.0.0"

    public var schemaVersion: String
    public var recipeId: UUID
    public var title: String
    public var createdAtUtc: String
    public var ladderRung: Int
    public var acquisition: RecipeAcquisitionSpec
    public var bottleTemplate: RecipeBottleTemplate
    public var launchConfig: RecipeLaunchConfig
    public var iconFileName: String?
    public var notes: String?

    public var id: UUID { recipeId }

    public init(
        schemaVersion: String = NotOverRecipe.currentSchemaVersion,
        recipeId: UUID = UUID(),
        title: String,
        createdAtUtc: String = ISO8601DateFormatter().string(from: Date()),
        ladderRung: Int = 1,
        acquisition: RecipeAcquisitionSpec,
        bottleTemplate: RecipeBottleTemplate,
        launchConfig: RecipeLaunchConfig,
        iconFileName: String? = nil,
        notes: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.recipeId = recipeId
        self.title = title
        self.createdAtUtc = createdAtUtc
        self.ladderRung = ladderRung
        self.acquisition = acquisition
        self.bottleTemplate = bottleTemplate
        self.launchConfig = launchConfig
        self.iconFileName = iconFileName
        self.notes = notes
    }
}
