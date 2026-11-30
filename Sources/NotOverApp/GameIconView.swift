import AppKit
import SwiftUI
import NotOverModels

@MainActor
final class GameIconCache {
    static let shared = GameIconCache()
    private var cache: [String: NSImage] = [:]
    private var misses: Set<String> = []

    func icon(for game: GameProfile) -> NSImage? {
        let key = "\(game.gameId.uuidString)-\(game.steamIntegration.steamAppId ?? 0)-\(game.executablePath)"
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

    private func resolveIcon(for game: GameProfile) -> NSImage? {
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

    /// Scans a PE executable (up to 8 MB) for an embedded PNG icon payload in .rsrc.
    private func extractEmbeddedPNGFromPE(at exeURL: URL) -> NSImage? {
        guard let handle = try? FileHandle(forReadingFrom: exeURL) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8 * 1024 * 1024), !data.isEmpty else { return nil }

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
