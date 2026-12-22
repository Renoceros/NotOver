import Foundation
import NotOverModels
import NotOverPE

public struct GraphicsRouter: Sendable {
    public init() {}

    public func resolveRoute(
        for metadata: PEMetadata,
        engine: EngineManifest,
        existingRoute: GraphicsRoute? = nil
    ) -> GraphicsRoute {
        if let existingRoute, existingRoute.selectionMode == .manualOverride {
            return existingRoute
        }

        let metalHudEnabled = existingRoute?.metalHudEnabled ?? false
        let metalFxSpatialScale = existingRoute?.metalFxSpatialScale ?? 1.0
        let apis = Set(metadata.importedGraphicsApis)
        let translators = engine.components.graphicsTranslators

        if apis.contains(.vulkan) {
            return GraphicsRoute(
                selectionMode: .autoFromPe,
                backend: .winevulkanPassthrough,
                vulkanIcd: .kosmickrisp,
                metalHudEnabled: metalHudEnabled,
                metalFxSpatialScale: metalFxSpatialScale
            )
        }

        if apis.contains(.d3d12) {
            let backend: GraphicsBackend = (translators.vkd3dProton != nil)
                ? .vkd3dProtonD3d12
                : .wined3dVulkan
            return GraphicsRoute(
                selectionMode: .autoFromPe,
                backend: backend,
                vulkanIcd: .kosmickrisp,
                metalHudEnabled: metalHudEnabled,
                metalFxSpatialScale: metalFxSpatialScale
            )
        }

        if apis.contains(.d3d11) || apis.contains(.d3d10) {
            if translators.dxmt != nil {
                return GraphicsRoute(
                    selectionMode: .autoFromPe,
                    backend: .dxmtD3d11,
                    vulkanIcd: .none,
                    metalHudEnabled: metalHudEnabled,
                    metalFxSpatialScale: metalFxSpatialScale
                )
            }
            return GraphicsRoute(
                selectionMode: .autoFromPe,
                backend: .wined3dVulkan,
                vulkanIcd: .kosmickrisp,
                metalHudEnabled: metalHudEnabled,
                metalFxSpatialScale: metalFxSpatialScale
            )
        }

        if apis.contains(.d3d9) || apis.contains(.d3d8) {
            if translators.dxvk != nil {
                return GraphicsRoute(
                    selectionMode: .autoFromPe,
                    backend: .dxvkD3d9,
                    vulkanIcd: .kosmickrisp,
                    metalHudEnabled: metalHudEnabled,
                    metalFxSpatialScale: metalFxSpatialScale
                )
            }
            if translators.d9mt != nil {
                return GraphicsRoute(
                    selectionMode: .autoFromPe,
                    backend: .d9mtD3d9,
                    vulkanIcd: .none,
                    metalHudEnabled: metalHudEnabled,
                    metalFxSpatialScale: metalFxSpatialScale
                )
            }
            return GraphicsRoute(
                selectionMode: .autoFromPe,
                backend: .wined3dVulkan,
                vulkanIcd: .kosmickrisp,
                metalHudEnabled: metalHudEnabled,
                metalFxSpatialScale: metalFxSpatialScale
            )
        }

        if apis.contains(.opengl) {
            return GraphicsRoute(
                selectionMode: .autoFromPe,
                backend: .zinkOpengl,
                vulkanIcd: .kosmickrisp,
                metalHudEnabled: metalHudEnabled,
                metalFxSpatialScale: metalFxSpatialScale
            )
        }

        if metadata.detectedRuntimeTags.contains(.chromiumEmbedded), translators.dxmt != nil {
            return GraphicsRoute(
                selectionMode: .autoFromPe,
                backend: .dxmtD3d11,
                vulkanIcd: .none,
                metalHudEnabled: metalHudEnabled,
                metalFxSpatialScale: metalFxSpatialScale
            )
        }

        return GraphicsRoute(
            selectionMode: .autoFromPe,
            backend: .gdiSoftware,
            vulkanIcd: .none,
            metalHudEnabled: metalHudEnabled,
            metalFxSpatialScale: metalFxSpatialScale
        )
    }

    /// Re-inspects an existing profile's executable and companion files, returning an updated
    /// profile (preserving manual overrides) when PE metadata or auto-route changes.
    public func refreshProfileIfNeeded(_ game: GameProfile, engine: EngineManifest) -> GameProfile? {
        let exeURL = URL(fileURLWithPath: game.executablePath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: exeURL.path),
              let freshMeta = try? PEBinaryInspector().inspect(executableURL: exeURL, scanCompanionDirectory: true) else {
            return nil
        }

        let updatedRoute: GraphicsRoute = (game.graphicsRoute.selectionMode == .autoFromPe)
            ? resolveRoute(for: freshMeta, engine: engine, existingRoute: game.graphicsRoute)
            : game.graphicsRoute

        guard freshMeta != game.peMetadata || updatedRoute != game.graphicsRoute else {
            return nil
        }

        var updated = game
        updated.peMetadata = freshMeta
        updated.graphicsRoute = updatedRoute
        return updated
    }
}
