import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverCore
import NotOverModels

/// Sheet for one-click importing a shared `.notover` bundle or `.notover.json` recipe.
struct ImportRecipeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore
    let initialFileURL: URL?

    @State private var selectedFilePath: String = ""
    @State private var inspected: InspectedRecipePackage?
    @State private var inspectError: String?
    @State private var externalTargetPath: String = ""
    @State private var externalInstallerURLs: [URL] = []
    @State private var selectedExistingBottleId: String = ""
    @State private var autoMatchedBottleName: String?
    @State private var launchAfterImport: Bool = true
    @State private var isImporting: Bool = false

    @State private var pendingInstallerOutcome: AppStore.InstallerRunOutcome?
    @State private var selectedPostInstallExePath: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Import .notover Package or Recipe")
                .font(.title3.bold())

            HStack(spacing: 8) {
                TextField("Path to .notover archive or .notover.json recipe", text: $selectedFilePath)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                    .onChange(of: selectedFilePath) { _, newVal in
                        inspectFile(path: newVal)
                    }
                Button("Browse...") {
                    chooseRecipeFile()
                }
                .fixedSize()
                .help("Pick a .notover archive or .json recipe file from Finder")
            }

            if let err = inspectError {
                Text(err)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
            } else if let pkg = inspected {
                recipeSummaryCard(pkg)
            }

            if let outcome = pendingInstallerOutcome {
                postInstallPickerCard(outcome)
            }

            HStack {
                if inspected?.recipe.acquisition.kind != .steamDepot && pendingInstallerOutcome == nil {
                    Toggle("Launch automatically after setup", isOn: $launchAfterImport)
                        .help("Start the game right after the bottle, display settings, and executables are provisioned")
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .disabled(isImporting)

                if let outcome = pendingInstallerOutcome {
                    Button("Finish Setup") {
                        finishInstallerImport(outcome)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedPostInstallExePath.isEmpty || isImporting)
                } else {
                    Button("Import & Setup") {
                        performImport()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canRunImport || isImporting || store.engines.isEmpty)
                    .help("Provision an APFS bottle with the recipe's Retina/DPI, graphics backend, verbs, and launch settings")
                }
            }
        }
        .padding(24)
        .frame(width: 640)
        .onAppear {
            if let initialFileURL {
                selectedFilePath = initialFileURL.path
                inspectFile(path: initialFileURL.path)
            }
        }
    }

    private var canRunImport: Bool {
        guard let pkg = inspected else { return false }
        switch pkg.recipe.acquisition.kind {
        case .bundledFiles, .steamDepot:
            return true
        case .installerRequired:
            return pkg.hasBundledPayload
                || !externalInstallerURLs.isEmpty
                || !externalTargetPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .externalExecutable:
            return !externalTargetPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    @ViewBuilder
    private func recipeSummaryCard(_ pkg: InspectedRecipePackage) -> some View {
        let r = pkg.recipe
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    if let iconData = pkg.extractedIconData, let img = NSImage(data: iconData) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.accentColor.opacity(0.15))
                            Image(systemName: "shippingbox.fill")
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                        }
                        .frame(width: 52, height: 52)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.title)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(r.acquisition.kind.displayLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(r.launchConfig.graphicsRoute.backend.displayLabel) · \(r.bottleTemplate.displayConfig.retinaMode ? "Retina" : "Standard") \(r.bottleTemplate.displayConfig.dpi) DPI · \(r.bottleTemplate.windowsVersion.rawValue.uppercased())")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if let notes = r.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if let urlStr = r.acquisition.downloadHintUrl, !urlStr.isEmpty {
                    Text("Download source: \(urlStr)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .foregroundStyle(Color.accentColor)
                }

                if !r.bottleTemplate.requiredVerbs.isEmpty {
                    Text("Required Verbs: \(r.bottleTemplate.requiredVerbs.joined(separator: ", "))")
                        .font(.caption.monospaced())
                }

                if !r.launchConfig.launchArguments.isEmpty {
                    Text("Launch Args: \(r.launchConfig.launchArguments.joined(separator: " "))")
                        .font(.caption.monospaced())
                }

                let steps = r.acquisition.resolvedInstallerSteps
                if steps.count > 1 || (r.acquisition.kind == .installerRequired && !steps.isEmpty) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(steps.count > 1 ? "Automated Installer Sequence (\(steps.count) steps):" : "Installer Step:")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                            Text("  \(idx + 1). \(step.fileName)\(step.preferInnoextract == true ? " [innoextract]" : "")")
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }

                if let hints = r.launchConfig.supervisedChildProcessHints, !hints.isEmpty {
                    Text("Chained Child Processes: \(hints.joined(separator: ", "))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                if r.acquisition.kind == .externalExecutable
                    || (r.acquisition.kind == .installerRequired && !pkg.hasBundledPayload) {
                    Divider()

                    if r.acquisition.kind == .externalExecutable {
                        if let matchedBottle = autoMatchedBottleName {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                Text("Auto-matched inside existing bottle '\(matchedBottle)' — ready to link without duplicating files.")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        } else if let relPath = r.acquisition.postInstallExecutableRelativePath {
                            Text("Expected inside bottle drive_c: \(relPath)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        if !store.bottles.isEmpty {
                            HStack(spacing: 8) {
                                Text("Target Bottle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Picker("Target Bottle", selection: $selectedExistingBottleId) {
                                    Text("Provision New Bottle (APFS Clone)").tag("")
                                    ForEach(store.bottles) { bottle in
                                        Text("Reuse: \(bottle.displayName)").tag(bottle.bottleId.uuidString)
                                    }
                                }
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        TextField(
                            r.acquisition.kind == .installerRequired
                                ? "Select your downloaded setup(s) (.exe / .msi)"
                                : "Select your downloaded \(r.acquisition.relativeExecutablePath ?? "game.exe")",
                            text: $externalTargetPath
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())

                        if r.acquisition.kind == .externalExecutable,
                           let bottleUUID = UUID(uuidString: selectedExistingBottleId),
                           let candidates = store.discoverBottleExecutables(bottleId: bottleUUID)?.candidates,
                           !candidates.isEmpty {
                            Menu("From Bottle") {
                                ForEach(candidates) { candidate in
                                    Button(candidate.relativePath) {
                                        externalTargetPath = candidate.url.path
                                    }
                                }
                            }
                            .controlSize(.small)
                            .fixedSize()
                            .help("Pick an installed .exe directly from the selected bottle's drive_c")
                        }

                        Button("Browse...") {
                            chooseExternalExecutable(allowMultiple: r.acquisition.kind == .installerRequired)
                        }
                        .controlSize(.small)
                        .fixedSize()
                    }
                    if r.acquisition.kind == .installerRequired && externalInstallerURLs.count > 1 {
                        Text("Queued \(externalInstallerURLs.count) external installers: \(externalInstallerURLs.map(\.lastPathComponent).joined(separator: " -> "))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private func postInstallPickerCard(_ outcome: AppStore.InstallerRunOutcome) -> some View {
        let choices = outcome.newCandidates.isEmpty ? outcome.allUserExecutables : outcome.newCandidates
        GroupBox("Select Installed Launcher / Game Executable") {
            VStack(alignment: .leading, spacing: 8) {
                if choices.isEmpty {
                    Text("No executables discovered inside drive_c after installer finished.")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Picker("Executable", selection: $selectedPostInstallExePath) {
                        ForEach(choices) { candidate in
                            Text(candidate.relativePath).tag(candidate.url.path)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(8)
        }
    }

    private func inspectFile(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            inspected = nil
            inspectError = nil
            selectedExistingBottleId = ""
            autoMatchedBottleName = nil
            return
        }
        do {
            let pkg = try store.inspectRecipeFile(at: URL(fileURLWithPath: trimmed))
            inspected = pkg
            inspectError = nil
            if pkg.recipe.acquisition.kind == .externalExecutable {
                if let match = NotOverRecipeService(paths: store.paths)
                    .findMatchingExecutableInExistingBottles(for: pkg.recipe, bottles: store.bottles) {
                    selectedExistingBottleId = match.bottle.bottleId.uuidString
                    externalTargetPath = match.executableURL.path
                    autoMatchedBottleName = match.bottle.displayName
                } else {
                    selectedExistingBottleId = ""
                    autoMatchedBottleName = nil
                }
            } else {
                selectedExistingBottleId = ""
                autoMatchedBottleName = nil
            }
        } catch {
            inspected = nil
            inspectError = error.localizedDescription
            selectedExistingBottleId = ""
            autoMatchedBottleName = nil
        }
    }

    private func chooseRecipeFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "notover") ?? .zip,
            .json,
            .zip
        ]
        panel.prompt = "Select Recipe"
        if panel.runModal() == .OK, let url = panel.url {
            selectedFilePath = url.path
            inspectFile(path: url.path)
        }
    }

    private func chooseExternalExecutable(allowMultiple: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = allowMultiple
        panel.prompt = allowMultiple ? "Select Setup(s)" : "Select File"
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            if allowMultiple {
                let ordered = GameInstallerService.orderInstallerSequence(panel.urls, preferredTitle: inspected?.recipe.title)
                externalInstallerURLs = ordered
                externalTargetPath = ordered.map(\.lastPathComponent).joined(separator: ", ")
            } else if let url = panel.url {
                externalInstallerURLs = []
                let cleanPath = url.standardizedFileURL.path
                externalTargetPath = cleanPath
                if let containingBottle = store.bottles.first(where: { bottle in
                    let driveC = store.paths.bottlesDirURL
                        .appendingPathComponent(bottle.bottleId.uuidString, isDirectory: true)
                        .appendingPathComponent("prefix/drive_c", isDirectory: true)
                        .standardizedFileURL.path
                    return cleanPath.hasPrefix(driveC + "/")
                }) {
                    selectedExistingBottleId = containingBottle.bottleId.uuidString
                    autoMatchedBottleName = nil
                }
            }
        }
    }

    private func performImport() {
        guard let pkg = inspected else { return }
        let r = pkg.recipe
        isImporting = true

        switch r.acquisition.kind {
        case .bundledFiles:
            Task {
                await store.importBundledRecipePackage(pkg, launchAfterImport: launchAfterImport)
                isImporting = false
                dismiss()
            }

        case .externalExecutable:
            let exeURL = URL(fileURLWithPath: externalTargetPath.trimmingCharacters(in: .whitespacesAndNewlines))
            let existingBottleUUID = UUID(uuidString: selectedExistingBottleId)
            Task {
                await store.addGame(
                    title: r.title,
                    executableURL: exeURL,
                    engineId: r.bottleTemplate.preferredEngineId,
                    existingBottleId: existingBottleUUID,
                    steamAppId: r.acquisition.steamAppId,
                    ladderRung: r.ladderRung,
                    recipe: r,
                    iconData: pkg.extractedIconData,
                    launchAfterAdd: launchAfterImport
                )
                isImporting = false
                dismiss()
            }

        case .steamDepot:
            guard let appId = r.acquisition.steamAppId else {
                inspectError = "Recipe specifies steam_depot without a valid steamAppId."
                isImporting = false
                return
            }
            store.installSteamWindowsDepot(
                appId: appId,
                title: r.title,
                ladderRung: r.ladderRung,
                recipe: r,
                iconData: pkg.extractedIconData,
                launchAfterInstall: launchAfterImport
            )
            isImporting = false
            dismiss()

        case .installerRequired:
            let extPath = externalTargetPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let externalURLs: [URL]
            if !externalInstallerURLs.isEmpty {
                externalURLs = externalInstallerURLs
            } else if !extPath.isEmpty {
                externalURLs = [URL(fileURLWithPath: extPath)]
            } else {
                externalURLs = []
            }
            Task {
                do {
                    let outcome = try await store.runRecipeInstallerSteps(
                        for: pkg,
                        externalInstallerURLs: externalURLs
                    )

                    let pool = outcome.newCandidates.isEmpty ? outcome.allUserExecutables : outcome.newCandidates
                    let targetRel = r.acquisition.postInstallExecutableRelativePath?.lowercased()
                    if let targetRel,
                       let exact = pool.first(where: { $0.relativePath.lowercased() == targetRel })
                        ?? pool.first(where: { $0.relativePath.lowercased().hasSuffix("/\(URL(fileURLWithPath: targetRel).lastPathComponent)") }) {
                        await store.addGame(
                            title: r.title,
                            executableURL: exact.url,
                            existingBottleId: outcome.bottle.bottleId,
                            steamAppId: r.acquisition.steamAppId,
                            ladderRung: r.ladderRung,
                            recipe: r,
                            iconData: pkg.extractedIconData,
                            launchAfterAdd: launchAfterImport
                        )
                        isImporting = false
                        dismiss()
                    } else {
                        pendingInstallerOutcome = outcome
                        selectedPostInstallExePath = pool.first?.url.path ?? ""
                        isImporting = false
                    }
                } catch {
                    inspectError = error.localizedDescription
                    isImporting = false
                }
            }
        }
    }

    private func finishInstallerImport(_ outcome: AppStore.InstallerRunOutcome) {
        guard let pkg = inspected, !selectedPostInstallExePath.isEmpty else { return }
        isImporting = true
        Task {
            await store.addGame(
                title: pkg.recipe.title,
                executableURL: URL(fileURLWithPath: selectedPostInstallExePath),
                existingBottleId: outcome.bottle.bottleId,
                steamAppId: pkg.recipe.acquisition.steamAppId,
                ladderRung: pkg.recipe.ladderRung,
                recipe: pkg.recipe,
                iconData: pkg.extractedIconData,
                launchAfterAdd: launchAfterImport
            )
            isImporting = false
            dismiss()
        }
    }
}
