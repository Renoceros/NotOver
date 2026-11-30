import Foundation
import NotOverModels

public actor EngineRegistryActor {
    public nonisolated let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func discoverEngines() throws -> [(manifest: EngineManifest, rootURL: URL)] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.enginesDirURL.path) else {
            return []
        }

        let subdirectories = try fm.contentsOfDirectory(
            at: paths.enginesDirURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).sorted { $0.lastPathComponent < $1.lastPathComponent }

        let decoder = JSONDecoder()
        var discovered: [(manifest: EngineManifest, rootURL: URL)] = []

        for candidateDir in subdirectories {
            try paths.validateContainment(candidateURL: candidateDir, inside: paths.enginesDirURL)

            let isDir = (try? candidateDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }

            let primaryManifestURL = candidateDir.appendingPathComponent("manifest.json", isDirectory: false)
            let fallbackManifestURL = candidateDir.appendingPathComponent("engine-manifest.json", isDirectory: false)

            let manifestURL: URL
            if fm.fileExists(atPath: primaryManifestURL.path) {
                manifestURL = primaryManifestURL
            } else if fm.fileExists(atPath: fallbackManifestURL.path) {
                manifestURL = fallbackManifestURL
            } else {
                continue
            }

            let data = try Data(contentsOf: manifestURL)
            let manifest = try decoder.decode(EngineManifest.self, from: data)

            guard manifest.schemaVersion == EngineManifest.currentSchemaVersion else {
                throw NotOverError.schemaMismatch(
                    expected: EngineManifest.currentSchemaVersion,
                    actual: manifest.schemaVersion
                )
            }

            guard manifest.provenance.fossOnlyVerified else {
                throw NotOverError.configurationInvalid(
                    reason: "Engine '\(manifest.engineId)' does not pass FOSS-only provenance verification."
                )
            }

            discovered.append((manifest: manifest, rootURL: candidateDir.standardizedFileURL))
        }

        return discovered
    }

    public func engine(id: String) throws -> (manifest: EngineManifest, rootURL: URL) {
        let engines = try discoverEngines()
        guard let match = engines.first(where: { $0.manifest.engineId == id }) else {
            throw NotOverError.engineNotFound(engineId: id)
        }
        return match
    }

    public func defaultEngine() throws -> (manifest: EngineManifest, rootURL: URL) {
        let engines = try discoverEngines()
        if let primary = engines.first(where: { $0.manifest.translationProfile == .arm64ecFex }) {
            return primary
        }
        if let diagnostic = engines.first(where: { $0.manifest.translationProfile == .x86_64RosettaDiagnostic }) {
            return diagnostic
        }
        throw NotOverError.engineNotFound(engineId: "default")
    }
}
