import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverCore
import NotOverModels

/// Sheet for exporting a game's working configuration into a shareable `.notover` bundle or sidecar recipe.
struct ExportRecipeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore
    let game: GameProfile

    @State private var acquisitionKind: RecipeAcquisitionKind = .externalExecutable
    @State private var includePayload: Bool = false
    @State private var customInstallerPath: String = ""
    @State private var installerArgsText: String = ""
    @State private var preferInnoextract: Bool = false
    @State private var downloadHintUrl: String = ""
    @State private var childProcessHintsText: String = ""
    @State private var notes: String = ""
    @State private var estimatedPayloadMB: Double?
    @State private var installerCompanionCount: Int = 0
    @State private var estimatedInstallerMB: Double?
    @State private var autoDetectedInstallerNotice: String?

    private var bottle: BottleConfig? {
        store.bottles.first { $0.bottleId == game.bottleId }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                GameIconView(game: game, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share / Export .notover — \(game.title)")
                        .font(.title3.bold())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Packages graphics backend, Retina/DPI, launch flags, verbs, icon, and setup workflow.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("Share Mode")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    Picker("", selection: $acquisitionKind) {
                        ForEach(RecipeAcquisitionKind.allCases, id: \.self) { kind in
                            Text(kind.displayLabel).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("Choose how your friend obtains the Windows files (bundled inside .notover, installer, Steam depot, or external launcher)")
                }

                if acquisitionKind == .bundledFiles {
                    GridRow {
                        Text("Payload Size")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("Include game folder inside .notover archive", isOn: $includePayload)
                                .help("Bundles the entire game working directory inside the .notover archive for true one-click import & run")
                            if let mb = estimatedPayloadMB {
                                Text(String(format: "Estimated directory size: %.1f MB", mb))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(mb > 1500 ? .orange : .secondary)
                            }
                        }
                    }
                }

                if acquisitionKind == .installerRequired {
                    GridRow {
                        Text("Installer File")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                TextField("Optional: bundle setup.exe / .msi (or leave blank if friend downloads it)", text: $customInstallerPath)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption.monospaced())
                                    .onChange(of: customInstallerPath) { _, newVal in
                                        updateInstallerStats(path: newVal)
                                    }
                                Button("Browse...") {
                                    chooseInstallerFile()
                                }
                                .controlSize(.small)
                                .fixedSize()
                                .help("Select an installer .exe/.msi to bundle (automatically includes matching -1.bin/.bin split chunks)")
                                if !customInstallerPath.isEmpty {
                                    Button("Clear") {
                                        customInstallerPath = ""
                                        autoDetectedInstallerNotice = nil
                                    }
                                    .controlSize(.small)
                                    .fixedSize()
                                    .help("Export settings-only .notover without bundling the installer binary")
                                }
                            }
                            if let notice = autoDetectedInstallerNotice {
                                Text(notice)
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                            if let mb = estimatedInstallerMB {
                                let binNote = installerCompanionCount > 0 ? " + \(installerCompanionCount) companion .bin chunk(s)" : ""
                                Text(String(format: "Installer payload\(binNote): %.1f MB", mb))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(mb > 1500 ? .orange : .secondary)
                            }
                            HStack(spacing: 12) {
                                TextField("Installer args (optional)", text: $installerArgsText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption.monospaced())
                                Toggle("Prefer innoextract", isOn: $preferInnoextract)
                                    .fixedSize()
                                    .help("Extract Inno Setup installers without running GUI setup when innoextract is installed")
                            }
                        }
                    }
                }

                if acquisitionKind == .externalExecutable {
                    GridRow {
                        Text("Recipe-Only")
                            .foregroundStyle(.secondary)
                        Text("Packages only settings & icon (~few KB). On import, NotOver automatically searches existing bottles' drive_c for '\(URL(fileURLWithPath: game.executablePath).lastPathComponent)'.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if acquisitionKind == .installerRequired || acquisitionKind == .externalExecutable {
                    GridRow {
                        Text("Download Link")
                            .foregroundStyle(.secondary)
                        TextField("Optional official download URL shown to your friend", text: $downloadHintUrl)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }
                }

                GridRow {
                    Text("Child Hints")
                        .foregroundStyle(.secondary)
                    TextField("Optional chained .exe hints (e.g. HYP.exe, HYSafeMode.exe)", text: $childProcessHintsText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .help("Comma-separated child executable names spawned after the bootstrapper exits cleanly")
                }

                GridRow {
                    Text("Friend Notes")
                        .foregroundStyle(.secondary)
                    TextField("Optional setup tips shown during import", text: $notes)
                        .textFieldStyle(.roundedBorder)
                }
            }

            if let bottle {
                GroupBox("Included Settings Snapshot") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bottle: \(bottle.windowsVersion.rawValue.uppercased()) · \(bottle.syncPrimitive.rawValue) · \(bottle.displayConfig.retinaMode ? "Retina" : "Standard") \(bottle.displayConfig.dpi) DPI · Verbs: \(bottle.installedVerbs.isEmpty ? "none" : bottle.installedVerbs.joined(separator: ", "))")
                        Text("Route: \(game.graphicsRoute.backend.displayLabel) | Args: \((game.launchArguments ?? []).isEmpty ? "none" : (game.launchArguments ?? []).joined(separator: " "))")
                    }
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
            }

            HStack(spacing: 10) {
                Button("Save Sidecar Next to .exe") {
                    let recipe = buildRecipe()
                    store.saveSidecarRecipeNextToExe(for: game, recipe: recipe)
                    dismiss()
                }
                .help("Save notover-recipe.json and icon.png directly alongside the game executable so NotOver auto-applies your config when adding the .exe")

                Spacer()

                Button("Cancel") { dismiss() }

                Button("Export .notover File...") {
                    exportArchiveWithSavePanel()
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy)
                .help("Export a renamed .zip (.notover) shareable file containing your recipe, icon, and optional game/installer payload")
            }
        }
        .padding(24)
        .frame(width: 650)
        .task {
            if game.steamIntegration.steamAppId != nil {
                acquisitionKind = .steamDepot
            } else if let bottle {
                let title = game.title
                let sharesBottle = store.otherGamesCount(sharingBottleWith: game) > 0
                let detected = await Task.detached(priority: .userInitiated) {
                    NotOverRecipeService().discoverInstallerSource(for: bottle, gameTitle: title)
                }.value
                let installerBelongsToThisGame = detected.map { rec in
                    !sharesBottle || rec.installerFileName.lowercased().contains(
                        title.lowercased().split(separator: " ").first.map(String.init) ?? title.lowercased()
                    )
                } ?? false
                if let detected, installerBelongsToThisGame {
                    acquisitionKind = .installerRequired
                    customInstallerPath = detected.installerPath
                    preferInnoextract = detected.usedInnoextract
                    if let args = detected.installerArguments, !args.isEmpty {
                        installerArgsText = args.joined(separator: " ")
                    }
                    autoDetectedInstallerNotice = "Auto-matched original installer: \(detected.installerFileName)"
                    updateInstallerStats(path: detected.installerPath)
                } else {
                    acquisitionKind = .externalExecutable
                }
            } else {
                acquisitionKind = .externalExecutable
            }
            if game.peMetadata.detectedRuntimeTags.contains(.chromiumEmbedded) {
                childProcessHintsText = "HYP.exe, HYSafeMode.exe"
            }
            computeDirectorySize()
        }
        .onChange(of: acquisitionKind) { _, newValue in
            includePayload = (newValue == .bundledFiles)
        }
    }

    private func buildRecipe() -> NotOverRecipe {
        let hints = childProcessHintsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let installerArgs = EditGameSheet.parseArguments(installerArgsText)
        let installerName = customInstallerPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : URL(fileURLWithPath: customInstallerPath).lastPathComponent

        return store.synthesizeExportRecipe(
            for: game,
            acquisitionKind: acquisitionKind,
            downloadHintUrl: downloadHintUrl,
            installerFileName: installerName,
            installerArguments: installerArgs.isEmpty ? nil : installerArgs,
            preferInnoextract: acquisitionKind == .installerRequired ? preferInnoextract : nil,
            childHints: hints.isEmpty ? nil : hints,
            notes: notes
        )
    }

    private func exportArchiveWithSavePanel() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "notover") ?? .zip]
        let safeStem = NotOverRecipeService.sanitizedFolderName(from: game.title)
        panel.nameFieldStringValue = "\(safeStem).notover"
        panel.prompt = "Export .notover"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        let recipe = buildRecipe()
        let payloadURLs: [URL]
        if acquisitionKind == .bundledFiles && includePayload {
            payloadURLs = [URL(fileURLWithPath: game.workingDirectory ?? URL(fileURLWithPath: game.executablePath).deletingLastPathComponent().path)]
        } else if acquisitionKind == .installerRequired {
            let trimmedInstaller = customInstallerPath.trimmingCharacters(in: .whitespacesAndNewlines)
            payloadURLs = trimmedInstaller.isEmpty
                ? []
                : NotOverRecipeService.installerCompanionFiles(for: URL(fileURLWithPath: trimmedInstaller))
        } else {
            payloadURLs = []
        }

        store.exportNotOverArchive(
            for: game,
            recipe: recipe,
            payloadSourceURLs: payloadURLs,
            destinationURL: destURL
        )
        dismiss()
    }

    private func updateInstallerStats(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            installerCompanionCount = 0
            estimatedInstallerMB = nil
            return
        }
        let targetURL = URL(fileURLWithPath: trimmed)
        Task.detached(priority: .utility) {
            let files = NotOverRecipeService.installerCompanionFiles(for: targetURL)
            let count = max(0, files.count - 1)
            let mb: Double? = files.isEmpty ? nil : Double(NotOverRecipeService.totalBytes(for: files)) / (1024.0 * 1024.0)
            await MainActor.run {
                installerCompanionCount = count
                estimatedInstallerMB = mb
            }
        }
    }

    private func chooseInstallerFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Installer"
        if panel.runModal() == .OK, let url = panel.url {
            customInstallerPath = url.path
        }
    }

    private func computeDirectorySize() {
        let dirPath = game.workingDirectory ?? URL(fileURLWithPath: game.executablePath).deletingLastPathComponent().path
        let dirURL = URL(fileURLWithPath: dirPath)
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            var totalBytes: Int64 = 0
            if let enumerator = fm.enumerator(at: dirURL, includingPropertiesForKeys: [.fileSizeKey]) {
                while let item = enumerator.nextObject() as? URL {
                    if let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                        totalBytes += Int64(size)
                    }
                }
            }
            let mb = Double(totalBytes) / (1024.0 * 1024.0)
            await MainActor.run {
                estimatedPayloadMB = mb
            }
        }
    }
}
