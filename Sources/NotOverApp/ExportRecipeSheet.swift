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
    @State private var installerURLs: [URL] = []
    @State private var discoveredSiblingURLs: [URL] = []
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
                        Text("Installer Steps")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Button("Select Setup(s)...") {
                                    chooseInstallerFiles(replace: true)
                                }
                                .controlSize(.small)
                                .fixedSize()
                                .help("Select one or more setup .exe/.msi files to bundle in execution order (base -> DLC -> patch; includes matching -1.bin chunks)")

                                Button("+ Add Setup...") {
                                    chooseInstallerFiles(replace: false)
                                }
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(installerURLs.isEmpty)
                                .help("Add a DLC, expansion, or patch installer to the sequence")

                                if installerURLs.count > 1 {
                                    Button("Auto-Order") {
                                        installerURLs = GameInstallerService.orderInstallerSequence(installerURLs, preferredTitle: game.title)
                                        updateInstallerStats()
                                    }
                                    .controlSize(.small)
                                    .fixedSize()
                                }

                                if !installerURLs.isEmpty {
                                    Button("Clear") {
                                        installerURLs = []
                                        discoveredSiblingURLs = []
                                        autoDetectedInstallerNotice = nil
                                        updateInstallerStats()
                                    }
                                    .controlSize(.small)
                                    .fixedSize()
                                    .help("Export settings-only .notover without bundling installer binaries")
                                }
                            }

                            if installerURLs.isEmpty {
                                Text("Leave empty to let your friend pick their downloaded setup(s), or select setup .exe/.msi file(s) to bundle inside .notover.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(Array(installerURLs.enumerated()), id: \.element.path) { index, url in
                                        HStack(spacing: 6) {
                                            Text("\(index + 1).")
                                                .font(.caption.monospaced().bold())
                                                .foregroundStyle(.secondary)
                                            Text(url.lastPathComponent)
                                                .font(.caption.monospaced())
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .help(url.path)
                                            Spacer()
                                            if installerURLs.count > 1 {
                                                Button {
                                                    moveInstaller(from: index, offset: -1)
                                                } label: {
                                                    Image(systemName: "arrow.up")
                                                }
                                                .buttonStyle(.borderless)
                                                .disabled(index == 0)

                                                Button {
                                                    moveInstaller(from: index, offset: 1)
                                                } label: {
                                                    Image(systemName: "arrow.down")
                                                }
                                                .buttonStyle(.borderless)
                                                .disabled(index == installerURLs.count - 1)
                                            }
                                            Button {
                                                installerURLs.remove(at: index)
                                                updateInstallerStats()
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.borderless)
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
                                    }
                                }
                            }

                            if !discoveredSiblingURLs.isEmpty {
                                HStack(spacing: 8) {
                                    Text("Detected \(discoveredSiblingURLs.count) sibling setup(s) (e.g. DLC / base game)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Include & Auto-Sequence") {
                                        installerURLs = GameInstallerService.orderInstallerSequence(
                                            installerURLs + discoveredSiblingURLs,
                                            preferredTitle: game.title
                                        )
                                        discoveredSiblingURLs = []
                                        updateInstallerStats()
                                    }
                                    .controlSize(.small)
                                }
                                .padding(6)
                                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }

                            if let notice = autoDetectedInstallerNotice {
                                Text(notice)
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                            if let mb = estimatedInstallerMB {
                                let binNote = installerCompanionCount > 0 ? " + \(installerCompanionCount) companion .bin chunk(s)" : ""
                                Text(String(format: "Total installer payload (\(installerURLs.count) setup(s)\(binNote)): %.1f MB", mb))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(mb > 1500 ? .orange : .secondary)
                            }
                            HStack(spacing: 12) {
                                TextField("Installer args (optional)", text: $installerArgsText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption.monospaced())
                                Toggle("Prefer innoextract", isOn: $preferInnoextract)
                                    .fixedSize()
                                    .help("Extract Inno Setup installers sequentially without running GUI setup when innoextract is installed")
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
                    let seedURL = URL(fileURLWithPath: detected.installerPath)
                    installerURLs = GameInstallerService.discoverSiblingInstallers(for: seedURL)
                    let service = GameInstallerService()
                    let allInno = installerURLs.allSatisfy { service.isInnoSetupInstaller(installerURL: $0) }
                    preferInnoextract = detected.usedInnoextract || allInno
                    if let args = detected.installerArguments, !args.isEmpty {
                        installerArgsText = args.joined(separator: " ")
                    }
                    autoDetectedInstallerNotice = installerURLs.count > 1
                        ? "Auto-matched & ordered \(installerURLs.count) setup(s): \(installerURLs.map(\.lastPathComponent).joined(separator: " -> "))"
                        : "Auto-matched original installer: \(detected.installerFileName)"
                    updateInstallerStats()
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
        let steps: [RecipeInstallerStep]? = installerURLs.isEmpty
            ? nil
            : installerURLs.map {
                RecipeInstallerStep(
                    fileName: $0.lastPathComponent,
                    arguments: installerArgs.isEmpty ? nil : installerArgs,
                    preferInnoextract: acquisitionKind == .installerRequired ? preferInnoextract : nil
                )
            }
        let installerName = installerURLs.first?.lastPathComponent

        return store.synthesizeExportRecipe(
            for: game,
            acquisitionKind: acquisitionKind,
            downloadHintUrl: downloadHintUrl,
            installerFileName: installerName,
            installerArguments: installerArgs.isEmpty ? nil : installerArgs,
            preferInnoextract: acquisitionKind == .installerRequired ? preferInnoextract : nil,
            installerSteps: steps,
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
            payloadURLs = installerURLs.isEmpty
                ? []
                : NotOverRecipeService.installerCompanionFiles(forMany: installerURLs)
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

    private func updateInstallerStats() {
        guard !installerURLs.isEmpty else {
            installerCompanionCount = 0
            estimatedInstallerMB = nil
            discoveredSiblingURLs = []
            return
        }
        let currentURLs = installerURLs
        let service = GameInstallerService()
        if currentURLs.allSatisfy({ service.isInnoSetupInstaller(installerURL: $0) }) {
            preferInnoextract = true
        }
        let currentSet = Set(currentURLs.map { $0.standardizedFileURL.path })
        if let seed = currentURLs.first {
            discoveredSiblingURLs = GameInstallerService.discoverSiblingInstallers(for: seed)
                .filter { !currentSet.contains($0.standardizedFileURL.path) }
        } else {
            discoveredSiblingURLs = []
        }

        Task.detached(priority: .utility) {
            let files = NotOverRecipeService.installerCompanionFiles(forMany: currentURLs)
            let count = max(0, files.count - currentURLs.count)
            let mb: Double? = files.isEmpty ? nil : Double(NotOverRecipeService.totalBytes(for: files)) / (1024.0 * 1024.0)
            await MainActor.run {
                installerCompanionCount = count
                estimatedInstallerMB = mb
            }
        }
    }

    private func moveInstaller(from index: Int, offset: Int) {
        let dest = index + offset
        guard installerURLs.indices.contains(index), installerURLs.indices.contains(dest) else { return }
        installerURLs.swapAt(index, dest)
    }

    private func chooseInstallerFiles(replace: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Select Setup(s)"
        var types: [UTType] = []
        if let exeType = UTType(filenameExtension: "exe") { types.append(exeType) }
        if let msiType = UTType(filenameExtension: "msi") { types.append(msiType) }
        if !types.isEmpty {
            panel.allowedContentTypes = types
        }
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let combined = replace ? panel.urls : (installerURLs + panel.urls)
            installerURLs = GameInstallerService.orderInstallerSequence(combined, preferredTitle: game.title)
            autoDetectedInstallerNotice = nil
            updateInstallerStats()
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
