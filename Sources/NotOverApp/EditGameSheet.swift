import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverCore
import NotOverModels

/// Sheet allowing users to customize a game's display title, icon artwork, launch arguments, and env overrides.
struct EditGameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore
    let game: GameProfile

    @State private var title: String = ""
    @State private var executablePath: String = ""
    @State private var launchArgsText: String = ""
    @State private var envText: String = ""
    @State private var pickedIconURL: URL?
    @State private var pickedIconData: Data?
    @State private var pickedIconPreview: NSImage?
    @State private var selectedCandidateId: String?
    @State private var discoveredIcons: [DiscoveredGameIconCandidate] = []
    @State private var isScanningIcons: Bool = false
    @State private var resetCustomIcon: Bool = false
    @State private var bottleCandidates: [InstallerExecutableCandidate] = []
    @State private var isSaving: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Game — \(game.title)")
                .font(.title3.bold())
                .lineLimit(1)
                .truncationMode(.middle)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("Game Icon")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 14) {
                            Group {
                                if let preview = pickedIconPreview {
                                    Image(nsImage: preview)
                                        .resizable()
                                        .interpolation(.high)
                                        .scaledToFill()
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                } else if resetCustomIcon {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Color.accentColor.opacity(0.15))
                                        Image(systemName: "arrow.counterclockwise")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    .frame(width: 56, height: 56)
                                } else {
                                    GameIconView(game: game, size: 56)
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.75)
                            )

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Button("Choose Image...") {
                                        chooseIconImage()
                                    }
                                    .controlSize(.small)
                                    .help("Pick a custom .png, .jpg, .icns, or .ico image for this game card")

                                    Button("Reset to Auto") {
                                        pickedIconURL = nil
                                        pickedIconData = nil
                                        pickedIconPreview = nil
                                        selectedCandidateId = nil
                                        resetCustomIcon = true
                                    }
                                    .controlSize(.small)
                                    .disabled(game.customIconPath == nil && pickedIconURL == nil && pickedIconData == nil)
                                    .help("Revert back to the automatic Steam, square folder, or embedded .exe icon")
                                }
                                Text("Custom icon is saved inside your NotOver profile directory.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if isScanningIcons || !discoveredIcons.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text("Found in Game Folder & Executable")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    if isScanningIcons {
                                        ProgressView()
                                            .controlSize(.mini)
                                    }
                                }

                                if !discoveredIcons.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(discoveredIcons) { candidate in
                                                let isSelected = selectedCandidateId == candidate.id
                                                Button {
                                                    selectCandidate(candidate)
                                                } label: {
                                                    ZStack(alignment: .bottomTrailing) {
                                                        Image(nsImage: candidate.previewImage)
                                                            .resizable()
                                                            .interpolation(.high)
                                                            .scaledToFill()
                                                            .frame(width: 44, height: 44)
                                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                            .overlay(
                                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                                    .stroke(
                                                                        isSelected ? Color.accentColor : Color.primary.opacity(0.14),
                                                                        lineWidth: isSelected ? 2 : 0.75
                                                                    )
                                                            )

                                                        if isSelected {
                                                            Image(systemName: "checkmark.circle.fill")
                                                                .font(.system(size: 13))
                                                                .foregroundStyle(.white, Color.accentColor)
                                                                .offset(x: 2, y: 2)
                                                        }
                                                    }
                                                    .padding(2)
                                                }
                                                .buttonStyle(.plain)
                                                .help("\(candidate.label) (\(candidate.pixelSizeText))")
                                            }
                                        }
                                    }
                                    .frame(height: 52)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Display Title")
                        .foregroundStyle(.secondary)
                    TextField("Game Title", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .help("Friendly display title shown in the Games grid and Launcher")
                }

                GridRow {
                    Text("Executable")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("/path/to/game.exe", text: $executablePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                        if !bottleCandidates.isEmpty {
                            Menu("From Bottle") {
                                ForEach(bottleCandidates) { candidate in
                                    Button(candidate.relativePath) {
                                        executablePath = candidate.url.path
                                    }
                                }
                            }
                            .controlSize(.small)
                            .fixedSize()
                            .help("Switch to another Windows .exe inside this game's bottle without deleting the bottle")
                        }
                        Button("Browse...") {
                            chooseExecutable()
                        }
                        .controlSize(.small)
                        .fixedSize()
                        .help("Relocate the target Windows .exe path")
                    }
                }

                GridRow {
                    Text("Launch Args")
                        .foregroundStyle(.secondary)
                    TextField("e.g. --force-opengl --in-process-gpu", text: $launchArgsText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .help("Space-separated command-line flags passed to the Windows executable")
                }

                GridRow {
                    Text("Env Overrides")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        TextEditor(text: $envText)
                            .font(.caption.monospaced())
                            .frame(height: 68)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                            )
                            .help("Optional KEY=VALUE pairs, one per line")
                        Toggle(
                            "Allow unsupported anti-cheat override (NOTOVER_ALLOW_UNSUPPORTED_ANTICHEAT=1)",
                            isOn: allowUnsupportedAntiCheatBinding
                        )
                        .font(.caption)
                        .help("Permit launching titles flagged with unsupported kernel anti-cheat markers")
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .help("Discard changes")

                Button("Save Changes") {
                    isSaving = true
                    let parsedArgs = Self.parseArguments(launchArgsText)
                    let parsedEnv = Self.parseEnvironment(envText)
                    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let exeURL = URL(fileURLWithPath: executablePath.trimmingCharacters(in: .whitespacesAndNewlines))
                    Task {
                        await store.updateGameDetails(
                            game: game,
                            title: cleanTitle.isEmpty ? game.title : cleanTitle,
                            executableURL: exeURL,
                            launchArguments: parsedArgs,
                            environmentOverrides: parsedEnv,
                            newIconURL: pickedIconURL,
                            newIconData: pickedIconData,
                            resetCustomIcon: resetCustomIcon
                        )
                        isSaving = false
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Persist title, custom icon, executable path, and launch flags")
            }
        }
        .padding(24)
        .frame(width: 620)
        .onAppear {
            title = game.title
            executablePath = game.executablePath
            launchArgsText = (game.launchArguments ?? []).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
            if let env = game.environmentOverrides, !env.isEmpty {
                envText = env.keys.sorted().map { "\($0)=\(env[$0] ?? "")" }.joined(separator: "\n")
            }
            bottleCandidates = store.discoverBottleExecutables(bottleId: game.bottleId, preferredTitle: game.title)?.candidates ?? []
        }
        .task(id: game.gameId) {
            isScanningIcons = true
            discoveredIcons = await GameIconCache.shared.discoverCandidates(for: game)
            isScanningIcons = false
        }
    }

    private func selectCandidate(_ candidate: DiscoveredGameIconCandidate) {
        selectedCandidateId = candidate.id
        resetCustomIcon = false
        pickedIconPreview = candidate.previewImage
        switch candidate.source {
        case .file(let url):
            pickedIconURL = url
            pickedIconData = nil
        case .embeddedExecutable(let rawData):
            pickedIconURL = nil
            if let tiff = candidate.previewImage.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let pngData = rep.representation(using: .png, properties: [:]) {
                pickedIconData = pngData
            } else {
                pickedIconData = rawData
            }
        }
    }

    private func chooseIconImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .icns, UTType(filenameExtension: "ico") ?? .image]
        panel.prompt = "Select Icon"
        if panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) {
            pickedIconURL = url
            pickedIconData = nil
            pickedIconPreview = img
            selectedCandidateId = nil
            resetCustomIcon = false
        }
    }

    private func chooseExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select .exe"
        if panel.runModal() == .OK, let url = panel.url {
            executablePath = url.path
        }
    }

    private var allowUnsupportedAntiCheatBinding: Binding<Bool> {
        Binding(
            get: {
                Self.parseEnvironment(envText)["NOTOVER_ALLOW_UNSUPPORTED_ANTICHEAT"] == "1"
            },
            set: { enabled in
                var lines = envText
                    .split(whereSeparator: \.isNewline)
                    .map(String.init)
                    .filter { line in
                        let key = line.split(separator: "=", maxSplits: 1).first?
                            .trimmingCharacters(in: .whitespaces) ?? ""
                        return key != "NOTOVER_ALLOW_UNSUPPORTED_ANTICHEAT"
                    }
                if enabled {
                    lines.append("NOTOVER_ALLOW_UNSUPPORTED_ANTICHEAT=1")
                }
                envText = lines.joined(separator: "\n")
            }
        )
    }

    static func parseArguments(_ raw: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        for ch in raw {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    static func parseEnvironment(_ raw: String) -> [String: String] {
        var map: [String: String] = [:]
        for line in raw.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let val = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                map[key] = val
            }
        }
        return map
    }
}
