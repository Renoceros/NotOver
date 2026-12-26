import Foundation

public enum TranslationProfile: String, Codable, Sendable, CaseIterable, Equatable {
    case arm64ecFex = "arm64ec-fex"
    case x86_64RosettaDiagnostic = "x86_64-rosetta-diagnostic"
}

public enum SPDXLicense: String, Codable, Sendable, CaseIterable, Equatable {
    case mit = "MIT"
    case lgpl2_1OrLater = "LGPL-2.1-or-later"
    case lgpl2_1Only = "LGPL-2.1-only"
    case zlib = "zlib"
    case apache2 = "Apache-2.0"
    case bsd2 = "BSD-2-Clause"
    case bsd3 = "BSD-3-Clause"
}

public enum ComponentBinaryArch: String, Codable, Sendable, CaseIterable, Equatable {
    case arm64ec
    case aarch64
    case x86_64
    case i386
    case machoArm64 = "macho-arm64"
}

public enum RuntimeEntitlement: String, Codable, Sendable, CaseIterable, Equatable {
    case allowJit = "com.apple.security.cs.allow-jit"
    case allowUnsignedExecutableMemory = "com.apple.security.cs.allow-unsigned-executable-memory"
    case disableLibraryValidation = "com.apple.security.cs.disable-library-validation"
}

public struct HostPlatformSpec: Codable, Sendable, Equatable {
    public var os: String
    public var minOsVersion: String
    public var arch: String
    public var pageSizeBytes: Int

    public init(
        os: String = "macos",
        minOsVersion: String = "26.0",
        arch: String = "arm64",
        pageSizeBytes: Int = 16384
    ) {
        self.os = os
        self.minOsVersion = minOsVersion
        self.arch = arch
        self.pageSizeBytes = pageSizeBytes
    }
}

public struct EngineProvenance: Codable, Sendable, Equatable {
    public var fossOnlyVerified: Bool
    public var builderRecipeCommit: String
    public var archiveSha256: String
    public var sourceReleaseUrl: String?

    public init(
        fossOnlyVerified: Bool = true,
        builderRecipeCommit: String,
        archiveSha256: String,
        sourceReleaseUrl: String? = nil
    ) {
        self.fossOnlyVerified = fossOnlyVerified
        self.builderRecipeCommit = builderRecipeCommit
        self.archiveSha256 = archiveSha256
        self.sourceReleaseUrl = sourceReleaseUrl
    }
}

public struct ComponentDescriptor: Codable, Sendable, Equatable {
    public var name: String
    public var version: String
    public var spdxLicense: SPDXLicense
    public var upstreamRepo: String
    public var commitOrTag: String
    public var peArch: ComponentBinaryArch?

    public init(
        name: String,
        version: String,
        spdxLicense: SPDXLicense,
        upstreamRepo: String,
        commitOrTag: String,
        peArch: ComponentBinaryArch? = nil
    ) {
        self.name = name
        self.version = version
        self.spdxLicense = spdxLicense
        self.upstreamRepo = upstreamRepo
        self.commitOrTag = commitOrTag
        self.peArch = peArch
    }
}

public struct GraphicsTranslatorsSpec: Codable, Sendable, Equatable {
    public var dxmt: ComponentDescriptor?
    public var dxvk: ComponentDescriptor?
    public var vkd3dProton: ComponentDescriptor?
    public var d9mt: ComponentDescriptor?

    public init(
        dxmt: ComponentDescriptor? = nil,
        dxvk: ComponentDescriptor? = nil,
        vkd3dProton: ComponentDescriptor? = nil,
        d9mt: ComponentDescriptor? = nil
    ) {
        self.dxmt = dxmt
        self.dxvk = dxvk
        self.vkd3dProton = vkd3dProton
        self.d9mt = d9mt
    }
}

public struct EngineComponents: Codable, Sendable, Equatable {
    public var wine: ComponentDescriptor
    public var cpuTranslator: ComponentDescriptor
    public var vulkanDriver: ComponentDescriptor
    public var graphicsTranslators: GraphicsTranslatorsSpec

    public init(
        wine: ComponentDescriptor,
        cpuTranslator: ComponentDescriptor,
        vulkanDriver: ComponentDescriptor,
        graphicsTranslators: GraphicsTranslatorsSpec
    ) {
        self.wine = wine
        self.cpuTranslator = cpuTranslator
        self.vulkanDriver = vulkanDriver
        self.graphicsTranslators = graphicsTranslators
    }
}

public struct EnginePaths: Codable, Sendable, Equatable {
    public var wineBinary: String
    public var wineserverBinary: String
    public var winebootBinary: String
    public var unixLibDir: String
    public var fexArm64ecDll: String?
    public var fexWow64Dll: String?
    public var vulkanIcdJson: String
    public var moltenVkFallbackIcdJson: String?
    public var dxmtDllDir: String?
    public var dxvkDllDir: String?
    public var vkd3dProtonDllDir: String?
    public var d9mtDllDir: String?
    public var goldenTemplatePrefixDir: String?

    public init(
        wineBinary: String,
        wineserverBinary: String,
        winebootBinary: String,
        unixLibDir: String,
        fexArm64ecDll: String? = nil,
        fexWow64Dll: String? = nil,
        vulkanIcdJson: String,
        moltenVkFallbackIcdJson: String? = nil,
        dxmtDllDir: String? = nil,
        dxvkDllDir: String? = nil,
        vkd3dProtonDllDir: String? = nil,
        d9mtDllDir: String? = nil,
        goldenTemplatePrefixDir: String? = nil
    ) {
        self.wineBinary = wineBinary
        self.wineserverBinary = wineserverBinary
        self.winebootBinary = winebootBinary
        self.unixLibDir = unixLibDir
        self.fexArm64ecDll = fexArm64ecDll
        self.fexWow64Dll = fexWow64Dll
        self.vulkanIcdJson = vulkanIcdJson
        self.moltenVkFallbackIcdJson = moltenVkFallbackIcdJson
        self.dxmtDllDir = dxmtDllDir
        self.dxvkDllDir = dxvkDllDir
        self.vkd3dProtonDllDir = vkd3dProtonDllDir
        self.d9mtDllDir = d9mtDllDir
        self.goldenTemplatePrefixDir = goldenTemplatePrefixDir
    }
}

public struct ResolvedEnginePaths: Sendable, Equatable {
    public let rootURL: URL
    public let wineBinaryURL: URL
    public let wineserverBinaryURL: URL
    public let winebootBinaryURL: URL
    public let unixLibDirURL: URL
    public let fexArm64ecDllURL: URL?
    public let fexWow64DllURL: URL?
    public let vulkanIcdJsonURL: URL
    public let moltenVkFallbackIcdJsonURL: URL?
    public let dxmtDllDirURL: URL?
    public let dxvkDllDirURL: URL?
    public let vkd3dProtonDllDirURL: URL?
    public let d9mtDllDirURL: URL?
    public let goldenTemplatePrefixDirURL: URL

    /// Resolves `unixLibDirURL/wine.app/Contents/MacOS/wine` when present so ARM64EC Wine
    /// processes receive the `custom-x18-abi-toggle` entitlement; falls back to `wineBinaryURL`.
    public var preferredWineLoaderURL: URL {
        let bundleLoaderURL = unixLibDirURL
            .appendingPathComponent("wine.app/Contents/MacOS/wine", isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: bundleLoaderURL.path) {
            return bundleLoaderURL
        }
        return wineBinaryURL
    }

    /// Synthesizes a sanitized Wine environment with unified `WINELOADER`, sync primitive,
    /// and Cellar `DYLD_FALLBACK_LIBRARY_PATH`.
    public func baseRuntimeEnvironment(
        prefixURL: URL,
        syncPrimitive: SyncPrimitive,
        wineDebug: String = "-all"
    ) -> [String: String] {
        let standardizedPrefixURL = prefixURL.standardizedFileURL
        let wineLoaderURL = preferredWineLoaderURL
        let wineLibURL = rootURL.appendingPathComponent("wine/lib").standardizedFileURL

        var dyldPaths: [String] = []
        for candidate in [unixLibDirURL.path, wineLibURL.path, "/usr/lib"] where !dyldPaths.contains(candidate) {
            dyldPaths.append(candidate)
        }

        var env: [String: String] = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "USER": ProcessInfo.processInfo.userName,
            "TMPDIR": NSTemporaryDirectory(),
            "PATH": "\(wineBinaryURL.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin",
            "WINEPREFIX": standardizedPrefixURL.path,
            "WINELOADER": wineLoaderURL.path,
            "WINESERVER": wineserverBinaryURL.path,
            "WINEDEBUG": wineDebug,
            "DYLD_FALLBACK_LIBRARY_PATH": dyldPaths.joined(separator: ":")
        ]

        switch syncPrimitive {
        case .msync:
            env["WINEMSYNC"] = "1"
        case .esync:
            env["WINEESYNC"] = "1"
        case .server:
            break
        }

        return env
    }
}

public struct EngineManifest: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = "1.0.0"

    public var schemaVersion: String
    public var engineId: String
    public var displayName: String
    public var version: String
    public var buildDateUtc: String
    public var hostPlatform: HostPlatformSpec
    public var translationProfile: TranslationProfile
    public var provenance: EngineProvenance
    public var components: EngineComponents
    public var paths: EnginePaths
    public var requiredEntitlements: [RuntimeEntitlement]

    public var id: String { engineId }

    public init(
        schemaVersion: String = EngineManifest.currentSchemaVersion,
        engineId: String,
        displayName: String,
        version: String,
        buildDateUtc: String,
        hostPlatform: HostPlatformSpec = HostPlatformSpec(),
        translationProfile: TranslationProfile,
        provenance: EngineProvenance,
        components: EngineComponents,
        paths: EnginePaths,
        requiredEntitlements: [RuntimeEntitlement]
    ) {
        self.schemaVersion = schemaVersion
        self.engineId = engineId
        self.displayName = displayName
        self.version = version
        self.buildDateUtc = buildDateUtc
        self.hostPlatform = hostPlatform
        self.translationProfile = translationProfile
        self.provenance = provenance
        self.components = components
        self.paths = paths
        self.requiredEntitlements = requiredEntitlements
    }

    public func resolvedPaths(rootDirectory: URL) -> ResolvedEnginePaths {
        func resolve(_ relative: String) -> URL {
            rootDirectory.appendingPathComponent(relative).standardizedFileURL
        }
        func resolveOptional(_ relative: String?) -> URL? {
            guard let relative, !relative.isEmpty else { return nil }
            return resolve(relative)
        }
        let templateURL = resolveOptional(paths.goldenTemplatePrefixDir)
            ?? rootDirectory.appendingPathComponent("template-prefix").standardizedFileURL

        return ResolvedEnginePaths(
            rootURL: rootDirectory.standardizedFileURL,
            wineBinaryURL: resolve(paths.wineBinary),
            wineserverBinaryURL: resolve(paths.wineserverBinary),
            winebootBinaryURL: resolve(paths.winebootBinary),
            unixLibDirURL: resolve(paths.unixLibDir),
            fexArm64ecDllURL: resolveOptional(paths.fexArm64ecDll),
            fexWow64DllURL: resolveOptional(paths.fexWow64Dll),
            vulkanIcdJsonURL: resolve(paths.vulkanIcdJson),
            moltenVkFallbackIcdJsonURL: resolveOptional(paths.moltenVkFallbackIcdJson),
            dxmtDllDirURL: resolveOptional(paths.dxmtDllDir),
            dxvkDllDirURL: resolveOptional(paths.dxvkDllDir),
            vkd3dProtonDllDirURL: resolveOptional(paths.vkd3dProtonDllDir),
            d9mtDllDirURL: resolveOptional(paths.d9mtDllDir),
            goldenTemplatePrefixDirURL: templateURL
        )
    }
}
