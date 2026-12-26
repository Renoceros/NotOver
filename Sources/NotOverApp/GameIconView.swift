import AppKit
import ImageIO
import Observation
import SwiftUI
import NotOverModels
import NotOverPE

struct DiscoveredGameIconCandidate: Identifiable {
    enum Source: Equatable {
        case file(URL)
        case embeddedExecutable(Data)
    }

    let id: String
    let label: String
    let pixelSizeText: String
    let source: Source
    let previewImage: NSImage
    let score: Int
}

private struct RawDiscoveredIconPayload: Sendable {
    enum PayloadKind: Sendable {
        case fileURL(URL)
        case imageData(Data)
    }

    let id: String
    let label: String
    let width: Int
    let height: Int
    let kind: PayloadKind
    let score: Int
}

private enum GameIconDiscovery {
    private static let supportedExtensions: Set<String> = [
        "ico", "icns", "png", "jpg", "jpeg", "webp", "bmp"
    ]

    private static let stopParentNames: Set<String> = [
        "drive_c", "program files", "program files (x86)", "games",
        "gog games", "steamapps", "common", "volumes", "applications", "users"
    ]

    private static let leafBinNames: Set<String> = [
        "x64", "x86", "win64", "win32", "bin", "binaries", "release", "shipping"
    ]

    private static let skippedSubdirNames: Set<String> = [
        "saves", "save", "mods", "logs", "log", "cache", "caches",
        "shaders", "shadervault", "locale", "locales", "sound", "sounds",
        "audio", "music", "video", "videos", "movies", "redist", "_commonredist"
    ]

    static func resolveFastIcon(for game: GameProfile) -> NSImage? {
        if let customPath = game.customIconPath,
           !customPath.isEmpty,
           FileManager.default.fileExists(atPath: customPath),
           let customImage = NSImage(contentsOfFile: customPath) {
            return customImage
        }

        if let appId = game.steamIntegration.steamAppId,
           let steamImage = loadSteamLibraryCacheIcon(appId: appId) {
            return steamImage
        }

        let exeURL = URL(fileURLWithPath: game.executablePath)
        if let siblingImage = loadSiblingIcon(near: exeURL) {
            return siblingImage
        }

        return nil
    }

    static func discoverAllPayloads(
        executablePath: String,
        title: String,
        steamAppId: Int?
    ) -> [RawDiscoveredIconPayload] {
        var results: [RawDiscoveredIconPayload] = []
        var seenIDs: Set<String> = []
        let exeURL = URL(fileURLWithPath: executablePath).standardizedFileURL

        if FileManager.default.fileExists(atPath: exeURL.path) {
            if let icoData = PEIconExtractor().extractICOData(from: exeURL),
               let dims = imageDimensions(from: icoData) {
                let id = "pe-rsrc-\(exeURL.path)"
                if seenIDs.insert(id).inserted {
                    results.append(RawDiscoveredIconPayload(
                        id: id,
                        label: "\(exeURL.lastPathComponent) Icon",
                        width: dims.width,
                        height: dims.height,
                        kind: .imageData(icoData),
                        score: 210
                    ))
                }
            } else if let pngData = extractEmbeddedPNGDataFromPE(at: exeURL),
                      let dims = imageDimensions(from: pngData) {
                let id = "pe-png-\(exeURL.path)"
                if seenIDs.insert(id).inserted {
                    results.append(RawDiscoveredIconPayload(
                        id: id,
                        label: "\(exeURL.lastPathComponent) Embedded",
                        width: dims.width,
                        height: dims.height,
                        kind: .imageData(pngData),
                        score: 195
                    ))
                }
            }
        }

        for candidate in discoverSquareFiles(nearExecutableURL: exeURL, gameTitle: title) {
            if seenIDs.insert(candidate.id).inserted {
                results.append(candidate)
            }
        }

        if let appId = steamAppId {
            for steamURL in discoverSteamCacheURLs(appId: appId) {
                guard let dims = imageDimensions(at: steamURL), dims.width > 0, dims.height > 0 else {
                    continue
                }
                let id = "file-\(steamURL.path)"
                if seenIDs.insert(id).inserted {
                    let ratio = Double(min(dims.width, dims.height)) / Double(max(dims.width, dims.height))
                    let score = ratio >= 0.8 ? 160 : 90
                    results.append(RawDiscoveredIconPayload(
                        id: id,
                        label: steamURL.lastPathComponent,
                        width: dims.width,
                        height: dims.height,
                        kind: .fileURL(steamURL),
                        score: score
                    ))
                }
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.width * lhs.height > rhs.width * rhs.height
        }
    }

    static func bestIconData(executablePath: String, title: String) -> Data? {
        let exeURL = URL(fileURLWithPath: executablePath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: exeURL.path) else {
            return nil
        }

        let dirPayloads = discoverSquareFiles(nearExecutableURL: exeURL, gameTitle: title)
        let peICO = PEIconExtractor().extractICOData(from: exeURL)
        let pePNG = peICO == nil ? extractEmbeddedPNGDataFromPE(at: exeURL) : nil

        // Prefer a clear named/folder icon when high-scoring; otherwise use PE .rsrc icon first.
        if let topDir = dirPayloads.first, topDir.score >= 165,
           case .fileURL(let url) = topDir.kind,
           let data = try? Data(contentsOf: url) {
            return data
        }

        if let peICO {
            return peICO
        }
        if let pePNG {
            return pePNG
        }
        if let topDir = dirPayloads.first,
           case .fileURL(let url) = topDir.kind {
            return try? Data(contentsOf: url)
        }
        return nil
    }

    private static func loadSteamLibraryCacheIcon(appId: Int) -> NSImage? {
        for url in discoverSteamCacheURLs(appId: appId) {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }

    private static func discoverSteamCacheURLs(appId: Int) -> [URL] {
        let fm = FileManager.default
        let libraryCacheRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Steam/appcache/librarycache", isDirectory: true)
        let appDir = libraryCacheRoot.appendingPathComponent(String(appId), isDirectory: true)

        var candidates: [URL] = [
            appDir.appendingPathComponent("library_600x900.jpg"),
            appDir.appendingPathComponent("header.jpg"),
            appDir.appendingPathComponent("library_header.jpg"),
            libraryCacheRoot.appendingPathComponent("\(appId)_library_600x900.jpg"),
            libraryCacheRoot.appendingPathComponent("\(appId)_header.jpg"),
            libraryCacheRoot.appendingPathComponent("\(appId)_icon.jpg")
        ]

        if let items = try? fm.contentsOfDirectory(at: appDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    candidates.append(item.appendingPathComponent("library_header.jpg"))
                    candidates.append(item.appendingPathComponent("library_600x900.jpg"))
                } else if item.pathExtension.lowercased() == "jpg" && item.deletingPathExtension().lastPathComponent.count == 40 {
                    candidates.append(item)
                }
            }
        }

        return candidates.filter { fm.fileExists(atPath: $0.path) }
    }

    private static func loadSiblingIcon(near exeURL: URL) -> NSImage? {
        let fm = FileManager.default
        let dir = exeURL.deletingLastPathComponent()
        let stem = exeURL.deletingPathExtension().lastPathComponent
        let candidates = [
            dir.appendingPathComponent("\(stem).ico"),
            dir.appendingPathComponent("\(stem).png"),
            dir.appendingPathComponent("icon.ico"),
            dir.appendingPathComponent("icon.png")
        ]
        for url in candidates where fm.fileExists(atPath: url.path) {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }

    private static func resolveGameRootDirectory(near exeURL: URL) -> URL {
        var root = exeURL.deletingLastPathComponent().standardizedFileURL
        for _ in 0..<2 {
            let currentName = root.lastPathComponent.lowercased()
            let parent = root.deletingLastPathComponent().standardizedFileURL
            let parentName = parent.lastPathComponent.lowercased()
            if parent.path == root.path || stopParentNames.contains(parentName) {
                break
            }
            if leafBinNames.contains(currentName) {
                root = parent
            } else {
                break
            }
        }
        return root
    }

    private static func discoverSquareFiles(nearExecutableURL exeURL: URL, gameTitle: String) -> [RawDiscoveredIconPayload] {
        let fm = FileManager.default
        let searchRoot = resolveGameRootDirectory(near: exeURL)
        guard fm.fileExists(atPath: searchRoot.path) else {
            return []
        }

        let normalizedStem = exeURL.deletingPathExtension().lastPathComponent.lowercased()
        let titleTokens = gameTitle
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 3 }

        var payloads: [RawDiscoveredIconPayload] = []
        var visitedEntries = 0
        let maxEntries = 750
        let maxDepth = 3

        guard let enumerator = fm.enumerator(
            at: searchRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        let rootComponentsCount = searchRoot.pathComponents.count
        for case let fileURL as URL in enumerator {
            visitedEntries += 1
            if visitedEntries > maxEntries { break }

            let relDepth = fileURL.pathComponents.count - rootComponentsCount
            let isDir = (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if relDepth >= maxDepth || skippedSubdirNames.contains(fileURL.lastPathComponent.lowercased()) {
                    enumerator.skipDescendants()
                }
                continue
            }

            let ext = fileURL.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else { continue }
            guard let dims = imageDimensions(at: fileURL) else { continue }

            let minSide = min(dims.width, dims.height)
            let maxSide = max(dims.width, dims.height)
            guard minSide >= 32, maxSide > 0 else { continue }
            let aspectRatio = Double(minSide) / Double(maxSide)
            guard aspectRatio >= 0.80 else { continue }

            let filenameLower = fileURL.deletingPathExtension().lastPathComponent.lowercased()
            let pathLower = fileURL.path.lowercased()

            var score = 60
            if ext == "ico" || ext == "icns" { score += 35 }
            if abs(dims.width - dims.height) <= 2 { score += 15 }
            if filenameLower == normalizedStem || filenameLower == "icon" { score += 55 }
            if filenameLower.contains("icon") || filenameLower.contains("logo") || filenameLower.contains("thumb") || filenameLower.contains("favicon") || filenameLower.contains("goggame") {
                score += 32
            }
            if titleTokens.contains(where: { filenameLower.contains($0) }) { score += 25 }
            if pathLower.contains("/app/") || pathLower.contains("/ico/") || pathLower.contains("/icons/") || pathLower.contains("/resources/") {
                score += 15
            }
            if minSide >= 128 && maxSide <= 1024 {
                score += 24
            } else if minSide >= 64 {
                score += 12
            }
            if relDepth <= 1 { score += 12 }

            let noiseKeywords = ["expand", "collapse", "arrow", "link-symbol", "cursor", "mask", "noise", "white", "black"]
            if noiseKeywords.contains(where: { filenameLower.contains($0) }) {
                score -= 55
            }

            let relPath = fileURL.path.replacingOccurrences(of: searchRoot.path + "/", with: "")
            payloads.append(RawDiscoveredIconPayload(
                id: "file-\(fileURL.standardizedFileURL.path)",
                label: relPath,
                width: dims.width,
                height: dims.height,
                kind: .fileURL(fileURL.standardizedFileURL),
                score: score
            ))
        }

        return payloads
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.width * lhs.height > rhs.width * rhs.height
            }
            .prefix(16)
            .map { $0 }
    }

    private static func imageDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return bestSquareDimensions(from: source)
    }

    private static func imageDimensions(from data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return bestSquareDimensions(from: source)
    }

    private static func bestSquareDimensions(from source: CGImageSource) -> (width: Int, height: Int)? {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        var best: (width: Int, height: Int)?
        var bestArea = 0
        for index in 0..<count {
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int else {
                continue
            }
            let area = width * height
            if area > bestArea {
                bestArea = area
                best = (width, height)
            }
        }
        return best
    }

    /// Scans the head (8 MB) and, for large binaries, tail (16 MB) of a PE executable for an embedded PNG payload.
    private static func extractEmbeddedPNGDataFromPE(at exeURL: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: exeURL) else { return nil }
        defer { try? handle.close() }

        let headLimit = 8 * 1024 * 1024
        if let headData = try? handle.read(upToCount: headLimit), !headData.isEmpty,
           let png = largestPNGData(in: headData) {
            return png
        }

        if let attrs = try? FileManager.default.attributesOfItem(atPath: exeURL.path),
           let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
           fileSize > UInt64(headLimit) {
            let tailWindow: UInt64 = 16 * 1024 * 1024
            let seekOffset = fileSize > tailWindow ? (fileSize - tailWindow) : UInt64(headLimit)
            if (try? handle.seek(toOffset: seekOffset)) != nil,
               let tailData = try? handle.readToEnd(), !tailData.isEmpty,
               let png = largestPNGData(in: tailData) {
                return png
            }
        }
        return nil
    }

    private static func largestPNGData(in data: Data) -> Data? {
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let pngFooter = Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])

        var searchStart = data.startIndex
        var bestSlice: Data?
        var bestArea: CGFloat = 0

        while let headerRange = data.range(of: pngHeader, options: [], in: searchStart..<data.endIndex) {
            guard let footerRange = data.range(of: pngFooter, options: [], in: headerRange.upperBound..<data.endIndex) else {
                break
            }
            let pngSlice = Data(data[headerRange.lowerBound..<footerRange.upperBound])
            if let dims = imageDimensions(from: pngSlice) {
                let area = CGFloat(dims.width * dims.height)
                if area > bestArea {
                    bestArea = area
                    bestSlice = pngSlice
                }
            }
            searchStart = footerRange.upperBound
        }
        return bestSlice
    }
}

@MainActor
@Observable
final class GameIconCache {
    static let shared = GameIconCache()

    private var cache: [String: NSImage] = [:]
    private var misses: Set<String> = []
    private var inFlightKeys: Set<String> = []

    func icon(for game: GameProfile) -> NSImage? {
        let key = cacheKey(for: game)
        if let cached = cache[key] {
            return cached
        }

        if let fast = GameIconDiscovery.resolveFastIcon(for: game) {
            cache[key] = fast
            return fast
        }

        if !misses.contains(key), !inFlightKeys.contains(key) {
            scheduleAsyncDiscovery(for: game, key: key)
        }
        return nil
    }

    func invalidate(gameId: UUID) {
        let prefix = "\(gameId.uuidString)-"
        cache.keys.filter { $0.hasPrefix(prefix) }.forEach { cache.removeValue(forKey: $0) }
        misses = misses.filter { !$0.hasPrefix(prefix) }
        inFlightKeys = inFlightKeys.filter { !$0.hasPrefix(prefix) }
    }

    func clearMisses() {
        misses.removeAll()
    }

    func pngData(for game: GameProfile) -> Data? {
        guard let image = icon(for: game),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }

    func discoverCandidates(for game: GameProfile) async -> [DiscoveredGameIconCandidate] {
        let executablePath = game.executablePath
        let title = game.title
        let steamAppId = game.steamIntegration.steamAppId

        let rawPayloads = await Task.detached(priority: .userInitiated) {
            GameIconDiscovery.discoverAllPayloads(
                executablePath: executablePath,
                title: title,
                steamAppId: steamAppId
            )
        }.value

        var result: [DiscoveredGameIconCandidate] = []
        result.reserveCapacity(rawPayloads.count)
        for item in rawPayloads {
            switch item.kind {
            case .fileURL(let url):
                guard let image = NSImage(contentsOf: url) else { continue }
                result.append(DiscoveredGameIconCandidate(
                    id: item.id,
                    label: item.label,
                    pixelSizeText: "\(item.width)×\(item.height)",
                    source: .file(url),
                    previewImage: image,
                    score: item.score
                ))
            case .imageData(let data):
                guard let image = NSImage(data: data) else { continue }
                result.append(DiscoveredGameIconCandidate(
                    id: item.id,
                    label: item.label,
                    pixelSizeText: "\(item.width)×\(item.height)",
                    source: .embeddedExecutable(data),
                    previewImage: image,
                    score: item.score
                ))
            }
        }
        return result
    }

    private func cacheKey(for game: GameProfile) -> String {
        "\(game.gameId.uuidString)-\(game.customIconPath ?? "")-\(game.steamIntegration.steamAppId ?? 0)-\(game.executablePath)"
    }

    private func scheduleAsyncDiscovery(for game: GameProfile, key: String) {
        inFlightKeys.insert(key)
        let executablePath = game.executablePath
        let title = game.title

        Task {
            let discoveredData = await Task.detached(priority: .utility) {
                GameIconDiscovery.bestIconData(executablePath: executablePath, title: title)
            }.value

            self.inFlightKeys.remove(key)
            if let discoveredData, let image = NSImage(data: discoveredData) {
                self.cache[key] = image
            } else {
                self.misses.insert(key)
            }
        }
    }
}

struct GameIconView: View {
    let game: GameProfile
    let size: CGFloat

    var body: some View {
        Group {
            if let nsImage = GameIconCache.shared.icon(for: game) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                            .stroke(Color.primary.opacity(0.14), lineWidth: 0.75)
                    )
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: size * 0.46, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: size, height: size)
            }
        }
    }
}

/// Atmospheric card/banner artwork backed by the game's icon or a deterministic tonal surface.
/// Strictly bounds hit-testing and layer rasterization so portrait artwork never bleeds into sibling grid rows.
struct GameArtworkBanner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let game: GameProfile
    var cornerRadius: CGFloat = 12
    var iconSize: CGFloat = 76
    var showCenteredIcon: Bool = true
    var isHovered: Bool = false

    private var accentHue: Double {
        let sum = game.title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Double(sum % 360) / 360.0
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let nsImage = GameIconCache.shared.icon(for: game) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .scaleEffect(1.32)
                        .blur(radius: 26)
                        .clipped()
                } else {
                    LinearGradient(
                        colors: [
                            Color(hue: accentHue, saturation: 0.48, brightness: 0.36),
                            Color(hue: (accentHue + 0.08).truncatingRemainder(dividingBy: 1.0), saturation: 0.56, brightness: 0.20)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                LinearGradient(
                    colors: [.black.opacity(0.08), .black.opacity(0.48)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                if showCenteredIcon {
                    if let nsImage = GameIconCache.shared.icon(for: game) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: iconSize, height: iconSize)
                            .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.22, style: .continuous))
                            .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
                            .overlay(
                                RoundedRectangle(cornerRadius: iconSize * 0.22, style: .continuous)
                                    .stroke(Color.white.opacity(0.28), lineWidth: 1)
                            )
                            .scaleEffect(isHovered && !reduceMotion ? 1.05 : 1.0)
                    } else {
                        Image(systemName: "gamecontroller.fill")
                            .font(.system(size: iconSize * 0.50, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .scaleEffect(isHovered && !reduceMotion ? 1.05 : 1.0)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .compositingGroup()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
            )
            .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
