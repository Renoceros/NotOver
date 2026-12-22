import Foundation
import NotOverModels

public struct AppPaths: Sendable, Equatable {
    public let rootURL: URL
    public let enginesDirURL: URL
    public let bottlesDirURL: URL
    public let profilesDirURL: URL
    public let shaderVaultDirURL: URL
    public let logsDirURL: URL
    public let probesDirURL: URL
    public let configFileURL: URL

    public static func defaultRootURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/NotOver", isDirectory: true)
            .standardizedFileURL
    }

    public init(rootURL: URL = AppPaths.defaultRootURL()) {
        let normalizedRoot = rootURL.standardizedFileURL
        self.rootURL = normalizedRoot
        self.enginesDirURL = normalizedRoot.appendingPathComponent("Engines", isDirectory: true)
        self.bottlesDirURL = normalizedRoot.appendingPathComponent("Bottles", isDirectory: true)
        self.profilesDirURL = normalizedRoot.appendingPathComponent("Profiles", isDirectory: true)
        self.shaderVaultDirURL = normalizedRoot.appendingPathComponent("ShaderVault", isDirectory: true)
        self.logsDirURL = normalizedRoot.appendingPathComponent("Logs", isDirectory: true)
        self.probesDirURL = normalizedRoot.appendingPathComponent("Probes", isDirectory: true)
        self.configFileURL = normalizedRoot.appendingPathComponent("config.json", isDirectory: false)
    }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        let directories = [
            rootURL,
            enginesDirURL,
            bottlesDirURL,
            profilesDirURL,
            shaderVaultDirURL,
            logsDirURL
        ]
        for directory in directories {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    public func validateContainment(candidateURL: URL, inside parentURL: URL) throws {
        let resolvedParent = Self.canonicalPath(for: parentURL, depth: 0)
        let resolvedCandidate = Self.canonicalPath(for: candidateURL, depth: 0)

        let isContained: Bool
        if resolvedParent == "/" {
            isContained = resolvedCandidate.hasPrefix("/")
        } else {
            isContained = resolvedCandidate == resolvedParent
                || resolvedCandidate.hasPrefix(resolvedParent + "/")
        }

        guard isContained else {
            throw NotOverError.pathEscapeDetected(
                path: candidateURL.path,
                allowedRoot: parentURL.path
            )
        }
    }

    static func canonicalPath(for url: URL, depth: Int) -> String {
        guard depth < 16 else {
            return url.resolvingSymlinksInPath().standardizedFileURL.path
        }

        let fm = FileManager.default
        var trailingComponents: [String] = []
        var probeURL = URL(fileURLWithPath: url.path)

        while probeURL.path != "/" {
            if let attrs = try? fm.attributesOfItem(atPath: probeURL.path) {
                let fileType = attrs[.type] as? FileAttributeType
                if fileType == .typeSymbolicLink,
                   let destination = try? fm.destinationOfSymbolicLink(atPath: probeURL.path) {
                    let resolvedTargetURL: URL
                    if destination.hasPrefix("/") {
                        resolvedTargetURL = URL(fileURLWithPath: destination)
                    } else {
                        resolvedTargetURL = probeURL
                            .deletingLastPathComponent()
                            .appendingPathComponent(destination)
                    }
                    var rebuilt = URL(fileURLWithPath: canonicalPath(for: resolvedTargetURL, depth: depth + 1))
                    for component in trailingComponents.reversed() {
                        rebuilt.appendPathComponent(component)
                    }
                    return canonicalPath(for: rebuilt.standardizedFileURL, depth: depth + 1)
                }
                break
            }
            trailingComponents.append(probeURL.lastPathComponent)
            let parent = probeURL.deletingLastPathComponent()
            if parent.path == probeURL.path {
                break
            }
            probeURL = parent
        }

        var resolvedBase = probeURL.resolvingSymlinksInPath().standardizedFileURL
        for component in trailingComponents.reversed() {
            resolvedBase.appendPathComponent(component)
        }
        var result = resolvedBase.standardizedFileURL.path
        if result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }
}
