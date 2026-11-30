import CryptoKit
import Foundation
import NotOverModels

public struct DependencyVerbSpec: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public let displayName: String
    public let category: String
    public let archiveFileName: String
    public let downloadURL: URL
    public let expectedSha256: String?
    public let installerArguments: [String]

    public init(
        id: String,
        displayName: String,
        category: String,
        archiveFileName: String,
        downloadURL: URL,
        expectedSha256: String? = nil,
        installerArguments: [String] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.category = category
        self.archiveFileName = archiveFileName
        self.downloadURL = downloadURL
        self.expectedSha256 = expectedSha256
        self.installerArguments = installerArguments
    }
}

public struct DependencyVerbInstaller: Sendable {
    public static let builtinCatalog: [DependencyVerbSpec] = [
        DependencyVerbSpec(
            id: "vcrun2022_x64",
            displayName: "Microsoft Visual C++ 2015-2022 Redistributable (x64)",
            category: "runtime",
            archiveFileName: "VC_redist.x64.exe",
            downloadURL: URL(string: "https://aka.ms/vs/17/release/vc_redist.x64.exe")!,
            installerArguments: ["/install", "/quiet", "/norestart"]
        ),
        DependencyVerbSpec(
            id: "vcrun2022_x86",
            displayName: "Microsoft Visual C++ 2015-2022 Redistributable (x86)",
            category: "runtime",
            archiveFileName: "VC_redist.x86.exe",
            downloadURL: URL(string: "https://aka.ms/vs/17/release/vc_redist.x86.exe")!,
            installerArguments: ["/install", "/quiet", "/norestart"]
        ),
        DependencyVerbSpec(
            id: "vcrun2013_x64",
            displayName: "Microsoft Visual C++ 2013 Redistributable (x64)",
            category: "runtime",
            archiveFileName: "vcredist_x64_2013.exe",
            downloadURL: URL(string: "https://aka.ms/highdpimfc2013x64enu")!,
            installerArguments: ["/install", "/quiet", "/norestart"]
        ),
        DependencyVerbSpec(
            id: "steam_client",
            displayName: "Valve Steam Client Bootstrapper (Required for .bind SteamStub DRM titles)",
            category: "storefront",
            archiveFileName: "SteamSetup.exe",
            downloadURL: URL(string: "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe")!,
            installerArguments: ["/S"]
        )
    ]

    public let cacheDirectoryURL: URL

    public static func defaultCacheDirectoryURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/NotOver/Verbs", isDirectory: true)
    }

    public init(cacheDirectoryURL: URL = DependencyVerbInstaller.defaultCacheDirectoryURL()) {
        self.cacheDirectoryURL = cacheDirectoryURL.standardizedFileURL
    }

    public func verb(id: String) throws -> DependencyVerbSpec {
        guard let spec = Self.builtinCatalog.first(where: { $0.id == id }) else {
            throw NotOverError.configurationInvalid(reason: "Unknown dependency verb '\(id)'.")
        }
        return spec
    }

    public func cachedArtifactURL(for spec: DependencyVerbSpec) -> URL {
        cacheDirectoryURL
            .appendingPathComponent(spec.id, isDirectory: true)
            .appendingPathComponent(spec.archiveFileName, isDirectory: false)
    }

    public func ensureCachedArtifact(for spec: DependencyVerbSpec) async throws -> URL {
        let fm = FileManager.default
        let targetURL = cachedArtifactURL(for: spec)
        try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if fm.fileExists(atPath: targetURL.path) {
            if try verifyDigestIfConfigured(fileURL: targetURL, expectedSha256: spec.expectedSha256) {
                return targetURL
            }
            try fm.removeItem(at: targetURL)
        }

        let (tempURL, response) = try await URLSession.shared.download(from: spec.downloadURL)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw NotOverError.configurationInvalid(
                reason: "Failed to download verb '\(spec.id)' (HTTP \(httpResponse.statusCode))."
            )
        }

        if fm.fileExists(atPath: targetURL.path) {
            try fm.removeItem(at: targetURL)
        }
        try fm.moveItem(at: tempURL, to: targetURL)

        guard try verifyDigestIfConfigured(fileURL: targetURL, expectedSha256: spec.expectedSha256) else {
            try? fm.removeItem(at: targetURL)
            throw NotOverError.configurationInvalid(
                reason: "SHA-256 verification failed for downloaded verb '\(spec.id)'."
            )
        }

        return targetURL
    }

    public func synthesizeVerbLaunchPlan(
        spec: DependencyVerbSpec,
        artifactURL: URL,
        bottle: BottleConfig,
        prefixURL: URL,
        engine: EngineManifest,
        engineRootURL: URL
    ) -> LaunchPlan {
        let resolved = engine.resolvedPaths(rootDirectory: engineRootURL)
        let wineLibURL = resolved.rootURL.appendingPathComponent("wine/lib").standardizedFileURL
        let dyldPaths = [resolved.unixLibDirURL.path, wineLibURL.path, "/usr/lib"].joined(separator: ":")

        var env: [String: String] = [
            "WINEPREFIX": prefixURL.standardizedFileURL.path,
            "WINELOADER": resolved.wineBinaryURL.path,
            "WINESERVER": resolved.wineserverBinaryURL.path,
            "WINEDEBUG": "-all",
            "WINEDLLOVERRIDES": "mscoree,mshtml=",
            "DYLD_FALLBACK_LIBRARY_PATH": dyldPaths
        ]
        if bottle.syncPrimitive == .msync {
            env["WINEMSYNC"] = "1"
        } else if bottle.syncPrimitive == .esync {
            env["WINEESYNC"] = "1"
        }

        return LaunchPlan(
            gameId: UUID(),
            title: "Verb \(spec.id)",
            bottleId: bottle.bottleId,
            engineId: engine.engineId,
            translationProfile: engine.translationProfile,
            prefixURL: prefixURL.standardizedFileURL,
            wineExecutableURL: resolved.wineBinaryURL,
            wineserverExecutableURL: resolved.wineserverBinaryURL,
            targetExecutableURL: artifactURL.standardizedFileURL,
            windowsExecutablePath: nil,
            workingDirectoryURL: artifactURL.deletingLastPathComponent().standardizedFileURL,
            arguments: spec.installerArguments,
            environment: env,
            dllStagingRules: [],
            steamAppIdToWrite: nil,
            graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
        )
    }

    public func sha256Hex(of fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func verifyDigestIfConfigured(fileURL: URL, expectedSha256: String?) throws -> Bool {
        guard let expectedSha256, !expectedSha256.isEmpty else {
            return true
        }
        let actual = try sha256Hex(of: fileURL)
        return actual.lowercased() == expectedSha256.lowercased()
    }
}
