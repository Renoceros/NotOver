import AppKit
import SwiftUI
import NotOverModels

@MainActor
final class GameIconCache {
    static let shared = GameIconCache()
    private var cache: [String: NSImage] = [:]
    private var misses: Set<String> = []

    func icon(for game: GameProfile) -> NSImage? {
        let key = "\(game.gameId.uuidString)-\(game.customIconPath ?? "")-\(game.steamIntegration.steamAppId ?? 0)-\(game.executablePath)"
        if let cached = cache[key] {
            return cached
        }
        if misses.contains(key) {
            return nil
        }

        if let loaded = resolveIcon(for: game) {
            cache[key] = loaded
            return loaded
        }
        misses.insert(key)
        return nil
    }

    func invalidate(gameId: UUID) {
        let prefix = "\(gameId.uuidString)-"
        cache.keys.filter { $0.hasPrefix(prefix) }.forEach { cache.removeValue(forKey: $0) }
        misses = misses.filter { !$0.hasPrefix(prefix) }
    }

    func pngData(for game: GameProfile) -> Data? {
        guard let image = icon(for: game),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }

    private func resolveIcon(for game: GameProfile) -> NSImage? {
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

        if let pePngImage = extractEmbeddedPNGFromPE(at: exeURL) {
            return pePngImage
        }

        return nil
    }

    private func loadSteamLibraryCacheIcon(appId: Int) -> NSImage? {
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

        for url in candidates where fm.fileExists(atPath: url.path) {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }

    private func loadSiblingIcon(near exeURL: URL) -> NSImage? {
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

    /// Scans the head (8 MB) and, for large binaries, tail (16 MB) of a PE executable for an embedded PNG icon payload.
    private func extractEmbeddedPNGFromPE(at exeURL: URL) -> NSImage? {
        guard let handle = try? FileHandle(forReadingFrom: exeURL) else { return nil }
        defer { try? handle.close() }

        let headLimit = 8 * 1024 * 1024
        if let headData = try? handle.read(upToCount: headLimit), !headData.isEmpty,
           let img = largestPNG(in: headData) {
            return img
        }

        if let attrs = try? FileManager.default.attributesOfItem(atPath: exeURL.path),
           let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
           fileSize > UInt64(headLimit) {
            let tailWindow: UInt64 = 16 * 1024 * 1024
            let seekOffset = fileSize > tailWindow ? (fileSize - tailWindow) : UInt64(headLimit)
            if (try? handle.seek(toOffset: seekOffset)) != nil,
               let tailData = try? handle.readToEnd(), !tailData.isEmpty,
               let img = largestPNG(in: tailData) {
                return img
            }
        }

        return nil
    }

    private func largestPNG(in data: Data) -> NSImage? {
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let pngFooter = Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])

        var searchStart = data.startIndex
        var bestImage: NSImage?
        var bestArea: CGFloat = 0

        while let headerRange = data.range(of: pngHeader, options: [], in: searchStart..<data.endIndex) {
            guard let footerRange = data.range(of: pngFooter, options: [], in: headerRange.upperBound..<data.endIndex) else {
                break
            }
            let pngSlice = data[headerRange.lowerBound..<footerRange.upperBound]
            if let img = NSImage(data: pngSlice) {
                let area = img.size.width * img.size.height
                if area > bestArea {
                    bestArea = area
                    bestImage = img
                }
            }
            searchStart = footerRange.upperBound
        }
        return bestImage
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
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
                    )
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: size * 0.48, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: size, height: size)
            }
        }
    }
}

/// Atmospheric card/banner artwork backed by the game's icon or a deterministic tonal surface.
struct GameArtworkBanner: View {
    let game: GameProfile
    var cornerRadius: CGFloat = 12
    var iconSize: CGFloat = 68

    private var accentHue: Double {
        let sum = game.title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Double(sum % 360) / 360.0
    }

    var body: some View {
        Color.clear
            .overlay {
                if let nsImage = GameIconCache.shared.icon(for: game) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 26)
                        .scaleEffect(1.3)
                        .overlay(Color.black.opacity(0.28))
                } else {
                    LinearGradient(
                        colors: [
                            Color(hue: accentHue, saturation: 0.45, brightness: 0.36),
                            Color(hue: (accentHue + 0.08).truncatingRemainder(dividingBy: 1.0), saturation: 0.55, brightness: 0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .clipped()
            .overlay {
                if let nsImage = GameIconCache.shared.icon(for: game) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.22, style: .continuous))
                        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                        .overlay(
                            RoundedRectangle(cornerRadius: iconSize * 0.22, style: .continuous)
                                .stroke(Color.white.opacity(0.24), lineWidth: 1)
                        )
                } else {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: iconSize * 0.52, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
