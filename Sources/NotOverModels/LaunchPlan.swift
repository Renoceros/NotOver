import Foundation

public struct DLLStagingRule: Sendable, Equatable, Codable {
    public var sourceURL: URL
    public var destinationSubdirectory: String
    public var dllFileName: String

    public init(sourceURL: URL, destinationSubdirectory: String, dllFileName: String) {
        self.sourceURL = sourceURL
        self.destinationSubdirectory = destinationSubdirectory
        self.dllFileName = dllFileName
    }
}

public struct LaunchPlan: Sendable, Equatable, Codable {
    public var gameId: UUID
    public var title: String
    public var bottleId: UUID
    public var engineId: String
    public var translationProfile: TranslationProfile
    public var prefixURL: URL
    public var wineExecutableURL: URL
    public var wineserverExecutableURL: URL
    public var targetExecutableURL: URL
    public var windowsExecutablePath: String?
    public var workingDirectoryURL: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var dllStagingRules: [DLLStagingRule]
    public var steamAppIdToWrite: Int?
    public var graphicsRoute: GraphicsRoute

    public init(
        gameId: UUID,
        title: String,
        bottleId: UUID,
        engineId: String,
        translationProfile: TranslationProfile,
        prefixURL: URL,
        wineExecutableURL: URL,
        wineserverExecutableURL: URL,
        targetExecutableURL: URL,
        windowsExecutablePath: String? = nil,
        workingDirectoryURL: URL,
        arguments: [String],
        environment: [String: String],
        dllStagingRules: [DLLStagingRule] = [],
        steamAppIdToWrite: Int? = nil,
        graphicsRoute: GraphicsRoute
    ) {
        self.gameId = gameId
        self.title = title
        self.bottleId = bottleId
        self.engineId = engineId
        self.translationProfile = translationProfile
        self.prefixURL = prefixURL
        self.wineExecutableURL = wineExecutableURL
        self.wineserverExecutableURL = wineserverExecutableURL
        self.targetExecutableURL = targetExecutableURL
        self.windowsExecutablePath = windowsExecutablePath
        self.workingDirectoryURL = workingDirectoryURL
        self.arguments = arguments
        self.environment = environment
        self.dllStagingRules = dllStagingRules
        self.steamAppIdToWrite = steamAppIdToWrite
        self.graphicsRoute = graphicsRoute
    }
}

public enum LogStreamSource: String, Sendable, Codable, Equatable {
    case stdout
    case stderr
    case supervisor
}

public struct LogEntry: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let source: LogStreamSource
    public let line: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        source: LogStreamSource,
        line: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.line = line
    }
}

public struct ProcessTelemetrySnapshot: Sendable, Codable, Equatable {
    public var pid: Int32
    public var elapsedSeconds: Double
    public var physicalFootprintMb: Double
    public var peakPhysicalFootprintMb: Double
    public var userCpuSeconds: Double
    public var systemCpuSeconds: Double

    public init(
        pid: Int32,
        elapsedSeconds: Double,
        physicalFootprintMb: Double,
        peakPhysicalFootprintMb: Double,
        userCpuSeconds: Double,
        systemCpuSeconds: Double
    ) {
        self.pid = pid
        self.elapsedSeconds = elapsedSeconds
        self.physicalFootprintMb = physicalFootprintMb
        self.peakPhysicalFootprintMb = peakPhysicalFootprintMb
        self.userCpuSeconds = userCpuSeconds
        self.systemCpuSeconds = systemCpuSeconds
    }
}

public struct ProcessExitSummary: Sendable, Codable, Equatable {
    public var exitCode: Int32
    public var terminatedBySignal: Int32?
    public var wallClockDurationMs: Int
    public var peakFootprintMb: Double
    public var reaperCleanShutdown: Bool
    public var timedOut: Bool
    public var logFileURL: URL?

    public init(
        exitCode: Int32,
        terminatedBySignal: Int32? = nil,
        wallClockDurationMs: Int,
        peakFootprintMb: Double,
        reaperCleanShutdown: Bool,
        timedOut: Bool = false,
        logFileURL: URL? = nil
    ) {
        self.exitCode = exitCode
        self.terminatedBySignal = terminatedBySignal
        self.wallClockDurationMs = wallClockDurationMs
        self.peakFootprintMb = peakFootprintMb
        self.reaperCleanShutdown = reaperCleanShutdown
        self.timedOut = timedOut
        self.logFileURL = logFileURL
    }
}
