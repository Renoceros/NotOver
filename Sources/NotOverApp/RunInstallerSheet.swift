import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverCore
import NotOverModels

struct RunInstallerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore
    let preselectedBottleId: UUID?

    private enum BottleChoice: String, CaseIterable {
        case newBottle = "Create New Bottle"
        case existingBottle = "Use Existing Bottle"
    }

    @State private var installerURLs: [URL] = []
    @State private var discoveredSiblingURLs: [URL] = []
    @State private var installerArgumentsText: String = ""
    @State private var bottleChoice: BottleChoice = .newBottle
    @State private var bottleName: String = ""
    @State private var selectedEngineId: String = ""
    @State private var windowsVersion: WindowsVersion = .win10
    @State private var selectedExistingBottleId: UUID?

    @State private var isRunningInstaller: Bool = false
    @State private var installerError: String?
    @State private var failedOutcome: AppStore.InstallerRunOutcome?
    @State private var runOutcome: AppStore.InstallerRunOutcome?
    @State private var detectedInnoSetup: Bool = false
    @State private var hasInnoextract: Bool = false
    @State private var showAllDriveCExecutables: Bool = false
    @State private var includeNoiseExecutables: Bool = false

    @State private var selectedExecutablePath: String = ""
    @State private var displayTitle: String = ""
    @State private var steamAppIdText: String = ""
    @State private var ladderRung: Int = 1
    @State private var previewMeta: PEMetadata?
    @State private var previewRoute: GraphicsRoute?
    @State private var inspectError: String?

    init(store: AppStore, preselectedBottleId: UUID? = nil) {
        self.store = store
        self.preselectedBottleId = preselectedBottleId
    }

    private var displayedCandidates: [InstallerExecutableCandidate] {
        guard let outcome = runOutcome else { return [] }
        let base = showAllDriveCExecutables || outcome.newCandidates.isEmpty
            ? outcome.allUserExecutables
            : outcome.newCandidates
        if includeNoiseExecutables {
            return base
        }
        let filtered = base.filter(\.isLikelyGameExecutable)
        return filtered.isEmpty ? base : filtered
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(runOutcome == nil ? "Run Windows Installer (.exe / .msi)" : "Select Installed Game Executable")
                .font(.title3.bold())
                .lineLimit(1)
                .truncationMode(.tail)

            if let outcome = runOutcome {
                postInstallSelectionView(outcome: outcome)
            } else {
                installerConfigurationView
            }
        }
        .padding(24)
        .frame(width: 640)
        .onAppear {
            hasInnoextract = (GameInstallerService.findInnoextractExecutable() != nil)
            if let preselectedBottleId {
                bottleChoice = .existingBottle
                selectedExistingBottleId = preselectedBottleId
            } else if selectedExistingBottleId == nil {
                selectedExistingBottleId = store.bottles.first?.bottleId
            }
        }
    }

    // MARK: - Step 1: Configure & Run Installer

    private var installerConfigurationView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Run one or more Windows installers (.exe or .msi) in sequence inside an isolated APFS bottle with Z:\\ quarantined. Base setups and DLC/expansion installers run in order, then NotOver scans drive_c for the installed game.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("Setup Queue")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Button("Select Setup(s)...") {
                                chooseInstallerFiles(replace: true)
                            }
                            .disabled(isRunningInstaller)
                            .help("Choose one or more Windows setup .exe or .msi installers (auto-sequenced base -> DLC -> patch)")

                            Button("+ Add Setup...") {
                                chooseInstallerFiles(replace: false)
                            }
                            .disabled(isRunningInstaller || installerURLs.isEmpty)
                            .help("Append another setup, DLC, or patch .exe/.msi to run next in the same bottle")

                            if installerURLs.count > 1 {
                                Button("Auto-Order") {
                                    installerURLs = GameInstallerService.orderInstallerSequence(installerURLs, preferredTitle: bottleName)
                                    refreshInstallerCapabilities()
                                }
                                .disabled(isRunningInstaller)
                                .help("Automatically order installers: base setup -> DLC/expansion -> patch")
                            }

                            if !installerURLs.isEmpty {
                                Button("Clear") {
                                    installerURLs = []
                                    discoveredSiblingURLs = []
                                    detectedInnoSetup = false
                                }
                                .disabled(isRunningInstaller)
                            }
                        }

                        if installerURLs.isEmpty {
                            Text("No installer selected. Select multiple files at once or add a DLC setup after the base installer.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(installerURLs.enumerated()), id: \.element.path) { index, url in
                                    HStack(spacing: 8) {
                                        Text("\(index + 1).")
                                            .font(.caption.monospaced().bold())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 22, alignment: .trailing)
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
                                            .disabled(index == 0 || isRunningInstaller)
                                            .help("Move earlier in sequence")

                                            Button {
                                                moveInstaller(from: index, offset: 1)
                                            } label: {
                                                Image(systemName: "arrow.down")
                                            }
                                            .buttonStyle(.borderless)
                                            .disabled(index == installerURLs.count - 1 || isRunningInstaller)
                                            .help("Move later in sequence")
                                        }
                                        Button {
                                            removeInstaller(at: index)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.borderless)
                                        .disabled(isRunningInstaller)
                                        .help("Remove from queue")
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }

                        if !discoveredSiblingURLs.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(Color.accentColor)
                                Text("Detected \(discoveredSiblingURLs.count) related setup(s) in folder (e.g. DLC/base)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Include & Auto-Sequence") {
                                    applyDiscoveredSiblings()
                                }
                                .controlSize(.small)
                                .buttonStyle(.bordered)
                                .disabled(isRunningInstaller)
                            }
                            .padding(8)
                            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if detectedInnoSetup {
                    GridRow {
                        Color.clear
                            .gridCellUnsizedAxes([.horizontal, .vertical])
                        HStack(alignment: .top, spacing: 8) {
                            Text("[INNO SETUP]")
                                .font(.caption.monospaced().bold())
                                .foregroundStyle(.blue)
                                .fixedSize()
                            Text(
                                hasInnoextract
                                    ? "Use 'Extract Directly' for multi-part GOG / Inno packages (auto-unpacks base + Space Age / DLC .bin chunks into one folder)."
                                    : "Install 'innoextract' (brew install innoextract) for direct extraction if Wine setup fails."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                GridRow {
                    Text("Arguments")
                        .foregroundStyle(.secondary)
                    TextField("", text: $installerArgumentsText, prompt: Text("Optional (e.g. /SILENT)"))
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .disabled(isRunningInstaller)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Target Bottle")
                        .foregroundStyle(.secondary)
                    Picker("", selection: $bottleChoice) {
                        ForEach(BottleChoice.allCases, id: \.self) { choice in
                            Text(choice.rawValue).tag(choice)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(isRunningInstaller || store.bottles.isEmpty)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("Create a fresh isolated APFS bottle for this game or run the installer inside an existing bottle")
                }

                if bottleChoice == .newBottle {
                    GridRow {
                        Text("Game / Bottle")
                            .foregroundStyle(.secondary)
                        TextField("", text: $bottleName, prompt: Text("Display name for bottle & game"))
                            .textFieldStyle(.roundedBorder)
                            .disabled(isRunningInstaller)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !store.engines.isEmpty {
                        GridRow {
                            Text("Engine Bundle")
                                .foregroundStyle(.secondary)
                            Picker("", selection: $selectedEngineId) {
                                Text("Default FOSS Engine").tag("")
                                ForEach(store.engines) { item in
                                    Text(item.manifest.engineId).tag(item.id)
                                }
                            }
                            .labelsHidden()
                            .disabled(isRunningInstaller)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help("Choose the FOSS Engine Bundle that powers this new bottle")
                        }
                    }

                    GridRow {
                        Text("Windows")
                            .foregroundStyle(.secondary)
                        Picker("", selection: $windowsVersion) {
                            ForEach(WindowsVersion.allCases, id: \.self) { ver in
                                Text(ver.rawValue.uppercased()).tag(ver)
                            }
                        }
                        .labelsHidden()
                        .disabled(isRunningInstaller)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help("Windows OS version reported by Wine during installation")
                    }
                } else if !store.bottles.isEmpty {
                    GridRow {
                        Text("Existing Bottle")
                            .foregroundStyle(.secondary)
                        Picker("", selection: $selectedExistingBottleId) {
                            ForEach(store.bottles) { bottle in
                                Text("\(bottle.displayName) (\(bottle.engineId))")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .tag(Optional(bottle.bottleId))
                            }
                        }
                        .labelsHidden()
                        .disabled(isRunningInstaller)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help("Run the installer inside this existing bottle (useful for DLCs, patches, or launchers)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isRunningInstaller {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Running installer in Wine... Complete the setup wizard in the installer window.")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop & Reap", role: .destructive) {
                        store.stopActiveInstaller()
                    }
                    .controlSize(.small)
                    .help("Terminate the installer process group and cleanly reap wineserver")
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }

            if let installerError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(installerError)
                        .font(.caption.monospaced())
                        .foregroundStyle(.red)

                    HStack(spacing: 10) {
                        Button("Show Console Logs") {
                            store.isConsoleExpanded = true
                        }
                        .controlSize(.small)
                        .help("Expand the Live Console Drawer to inspect Wine stdout/stderr details")

                        if let failed = failedOutcome, failed.isInnoSetup, failed.hasInnoextractTool {
                            Button("Extract Directly (innoextract)") {
                                startInnoextractRun()
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .help("Unpack this Inno Setup / GOG installer natively into drive_c/Games using open-source innoextract")
                        }

                        if let failed = failedOutcome {
                            Button("Inspect Bottle Anyway") {
                                runOutcome = failed
                                failedOutcome = nil
                            }
                            .controlSize(.small)
                            .help("Open the executable picker for this bottle even though setup returned an error")
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 10) {
                if let existingId = selectedExistingBottleId ?? preselectedBottleId,
                   bottleChoice == .existingBottle,
                   !isRunningInstaller {
                    Button("Skip to Pick .exe") {
                        skipToExecutableSelection(bottleId: existingId)
                    }
                    .help("Skip running an installer and pick an executable already inside this bottle's drive_c")
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .disabled(isRunningInstaller)
                    .help("Close without running the installer")

                if detectedInnoSetup && hasInnoextract {
                    Button("Extract Directly") {
                        startInnoextractRun()
                    }
                    .disabled(
                        isRunningInstaller
                            || installerURLs.isEmpty
                            || store.engines.isEmpty
                            || (bottleChoice == .existingBottle && selectedExistingBottleId == nil)
                    )
                    .help("Extract all queued Inno Setup / GOG installers directly into drive_c/Games in order using open-source innoextract")
                }

                Button("Run Installer") {
                    startInstallerRun()
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    isRunningInstaller
                        || installerURLs.isEmpty
                        || store.engines.isEmpty
                        || (bottleChoice == .existingBottle && selectedExistingBottleId == nil)
                )
                .help("Provision or load the target bottle, map installer media cleanly as I:\\, and run queued setups sequentially")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Step 2: Select Installed Executable

    private func postInstallSelectionView(outcome: AppStore.InstallerRunOutcome) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Bottle: \(outcome.bottle.displayName) · Exit: \(outcome.exitCode) · Clean Reap: \(outcome.cleanReap ? "YES" : "NO")")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Rescan drive_c") {
                    rescanBottle(bottle: outcome.bottle, prefixURL: outcome.prefixURL)
                }
                .controlSize(.small)
                .fixedSize()
                .help("Re-scan the bottle's drive_c folder for Windows executables")
            }

            HStack {
                Toggle("Show all drive_c executables", isOn: $showAllDriveCExecutables)
                    .help("Include pre-existing executables inside drive_c in addition to newly installed files")
                Spacer()
                Toggle("Show helpers & uninstallers", isOn: $includeNoiseExecutables)
                    .help("Include setup, uninstaller, redistributable, and crash-handler executables")
            }
            .font(.caption)

            GroupBox("Discovered Executables (\(displayedCandidates.count))") {
                if displayedCandidates.isEmpty {
                    Text("No new executables detected automatically. Enable 'Show all drive_c executables' or click Browse below.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(displayedCandidates) { candidate in
                                let isSelected = selectedExecutablePath == candidate.url.path
                                Button {
                                    selectCandidate(candidate)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(candidate.relativePath)
                                                .font(.caption.monospaced().bold())
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Text("Suggested Title: \(candidate.displayName) · \(formatByteCount(candidate.fileSizeBytes))")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03),
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                                }
                                .buttonStyle(.plain)
                                .help("Select \(candidate.relativePath) and inspect its PE metadata")
                            }
                        }
                        .padding(4)
                    }
                    .frame(maxHeight: 170)
                }
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("Game .exe")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    HStack(spacing: 8) {
                        TextField("", text: $selectedExecutablePath, prompt: Text("/path/to/game.exe"))
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                            .onChange(of: selectedExecutablePath) { _, newValue in
                                runLiveInspect(path: newValue, engineId: outcome.bottle.engineId)
                            }
                        Button("Browse...") {
                            chooseInstalledExecutable(startingAt: outcome.prefixURL.appendingPathComponent("drive_c", isDirectory: true))
                        }
                        .fixedSize()
                        .help("Browse inside the bottle's drive_c (or external folder) for the game executable")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Display Title")
                        .foregroundStyle(.secondary)
                    TextField("", text: $displayTitle, prompt: Text("Game display name"))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Steam AppID")
                        .foregroundStyle(.secondary)
                    TextField("", text: $steamAppIdText, prompt: Text("Optional"))
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Ladder Rung")
                        .foregroundStyle(.secondary)
                    Stepper("Rung \(ladderRung)", value: $ladderRung, in: 0...5)
                        .help("Assign a validation ladder rung (0-5) for library sorting")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let meta = previewMeta {
                VStack(alignment: .leading, spacing: 4) {
                    Text("[AUTO-INSPECTED PE METADATA]")
                        .font(.caption.monospaced().bold())
                    Text("Arch: \(meta.machine.rawValue) · Graphics: \(meta.importedGraphicsApis.map(\.rawValue).joined(separator: ", "))")
                        .font(.caption.monospaced())
                    if let route = previewRoute {
                        Text("Selected Route: \(route.backend.displayLabel) (ICD: \(route.vulkanIcd.rawValue))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.green)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            } else if let inspectError {
                Text(inspectError)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Run Another Installer") {
                    runOutcome = nil
                    bottleChoice = .existingBottle
                    selectedExistingBottleId = outcome.bottle.bottleId
                    installerURLs = []
                    discoveredSiblingURLs = []
                }
                .help("Run another setup, patch, or DLC installer inside this same bottle")

                Spacer()

                Button("Close Without Adding") {
                    dismiss()
                }
                .help("Keep the bottle and installed files without registering a new library entry")

                Button("Add to Library") {
                    addSelectedGame(inBottle: outcome.bottle.bottleId)
                }
                .buttonStyle(.borderedProminent)
                .disabled(previewMeta == nil)
                .help("Register the selected executable with this bottle in your NotOver library")
            }
        }
    }

    // MARK: - Actions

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
            installerURLs = GameInstallerService.orderInstallerSequence(combined, preferredTitle: bottleName)
            refreshInstallerCapabilities()
            if bottleName.isEmpty, let first = installerURLs.first {
                bottleName = deriveCleanBottleName(from: first)
            }
        }
    }

    private func applyDiscoveredSiblings() {
        let merged = installerURLs + discoveredSiblingURLs
        installerURLs = GameInstallerService.orderInstallerSequence(merged, preferredTitle: bottleName)
        discoveredSiblingURLs = []
        refreshInstallerCapabilities()
    }

    private func moveInstaller(from index: Int, offset: Int) {
        let dest = index + offset
        guard installerURLs.indices.contains(index), installerURLs.indices.contains(dest) else { return }
        installerURLs.swapAt(index, dest)
    }

    private func removeInstaller(at index: Int) {
        guard installerURLs.indices.contains(index) else { return }
        installerURLs.remove(at: index)
        refreshInstallerCapabilities()
    }

    private func chooseInstalledExecutable(startingAt directoryURL: URL) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = directoryURL
        panel.prompt = "Select Game .exe"
        if panel.runModal() == .OK, let url = panel.url {
            selectedExecutablePath = url.path
            if displayTitle.isEmpty {
                displayTitle = url.deletingPathExtension().lastPathComponent
            }
            runLiveInspect(path: url.path, engineId: runOutcome?.bottle.engineId)
        }
    }

    private func startInstallerRun() {
        guard let firstURL = installerURLs.first else { return }
        let args = installerArgumentsText
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        let cleanTitle = bottleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? deriveCleanBottleName(from: firstURL)
            : bottleName.trimmingCharacters(in: .whitespacesAndNewlines)

        let target: AppStore.InstallerBottleTarget
        if bottleChoice == .existingBottle, let existingId = selectedExistingBottleId {
            target = .existingBottle(bottleId: existingId)
        } else {
            let eng = selectedEngineId.isEmpty ? nil : selectedEngineId
            target = .newBottle(
                name: "\(cleanTitle) Bottle",
                engineId: eng,
                windowsVersion: windowsVersion
            )
        }

        installerError = nil
        failedOutcome = nil
        isRunningInstaller = true

        let queuedURLs = installerURLs
        let perStepArgs = queuedURLs.map { _ in args }

        Task {
            defer { isRunningInstaller = false }
            do {
                let outcome = try await store.runGameInstallerSequence(
                    installerURLs: queuedURLs,
                    perStepArguments: perStepArgs,
                    target: target,
                    preferredTitle: cleanTitle
                )
                if outcome.failedWithoutExecutables {
                    bottleChoice = .existingBottle
                    selectedExistingBottleId = outcome.bottle.bottleId
                    failedOutcome = outcome
                    installerError = outcome.isInnoSetup
                        ? "Wine setup exited with code \(outcome.exitCode) before installing files (check Live Console Logs — 32-bit WoW64 Inno installers can hit wow64cpu stack overflow on Wine osx64)."
                        : "Installer exited with code \(outcome.exitCode) and no new executables were found in drive_c. Inspect the Live Console Drawer for details."
                    return
                }
                runOutcome = outcome
                if let best = outcome.newCandidates.first(where: \.isLikelyGameExecutable)
                    ?? outcome.newCandidates.first
                    ?? outcome.allUserExecutables.first(where: \.isLikelyGameExecutable) {
                    selectCandidate(best)
                }
            } catch {
                installerError = error.localizedDescription
            }
        }
    }

    private func startInnoextractRun() {
        guard let firstURL = installerURLs.first else { return }
        let cleanTitle = bottleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? deriveCleanBottleName(from: firstURL)
            : bottleName.trimmingCharacters(in: .whitespacesAndNewlines)

        let target: AppStore.InstallerBottleTarget
        if bottleChoice == .existingBottle, let existingId = selectedExistingBottleId {
            target = .existingBottle(bottleId: existingId)
        } else {
            let eng = selectedEngineId.isEmpty ? nil : selectedEngineId
            target = .newBottle(
                name: "\(cleanTitle) Bottle",
                engineId: eng,
                windowsVersion: windowsVersion
            )
        }

        installerError = nil
        failedOutcome = nil
        isRunningInstaller = true

        let queuedURLs = installerURLs
        Task {
            defer { isRunningInstaller = false }
            do {
                let outcome = try await store.extractInnoSetupInstallerSequence(
                    installerURLs: queuedURLs,
                    target: target,
                    installFolderName: cleanTitle,
                    preferredTitle: cleanTitle
                )
                if outcome.failedWithoutExecutables {
                    bottleChoice = .existingBottle
                    selectedExistingBottleId = outcome.bottle.bottleId
                    failedOutcome = outcome
                    installerError = "innoextract exited with code \(outcome.exitCode) and extracted no executables."
                    return
                }
                runOutcome = outcome
                if let best = outcome.newCandidates.first(where: \.isLikelyGameExecutable)
                    ?? outcome.newCandidates.first
                    ?? outcome.allUserExecutables.first(where: \.isLikelyGameExecutable) {
                    selectCandidate(best)
                }
            } catch {
                installerError = error.localizedDescription
            }
        }
    }

    private func refreshInstallerCapabilities() {
        guard !installerURLs.isEmpty else {
            detectedInnoSetup = false
            discoveredSiblingURLs = []
            return
        }
        hasInnoextract = (GameInstallerService.findInnoextractExecutable() != nil)
        let service = GameInstallerService(paths: store.paths)
        detectedInnoSetup = installerURLs.allSatisfy { service.isInnoSetupInstaller(installerURL: $0) }
        let currentSet = Set(installerURLs.map { $0.standardizedFileURL.path })
        if let seed = installerURLs.first {
            let siblings = GameInstallerService.discoverSiblingInstallers(for: seed)
            discoveredSiblingURLs = siblings.filter { !currentSet.contains($0.standardizedFileURL.path) }
        } else {
            discoveredSiblingURLs = []
        }
    }

    private func skipToExecutableSelection(bottleId: UUID) {
        guard let bottle = store.bottles.first(where: { $0.bottleId == bottleId }),
              let discovered = store.discoverBottleExecutables(bottleId: bottleId) else {
            return
        }
        let outcome = AppStore.InstallerRunOutcome(
            bottle: bottle,
            prefixURL: discovered.prefixURL,
            exitCode: 0,
            cleanReap: true,
            isInnoSetup: detectedInnoSetup,
            hasInnoextractTool: hasInnoextract,
            usedInnoextract: false,
            newCandidates: discovered.candidates,
            allUserExecutables: discovered.candidates
        )
        runOutcome = outcome
        if let best = discovered.candidates.first(where: \.isLikelyGameExecutable) ?? discovered.candidates.first {
            selectCandidate(best)
        }
    }

    private func rescanBottle(bottle: BottleConfig, prefixURL: URL) {
        guard let discovered = store.discoverBottleExecutables(
            bottleId: bottle.bottleId,
            preferredTitle: bottleName.isEmpty ? displayTitle : bottleName
        ) else { return }
        runOutcome = AppStore.InstallerRunOutcome(
            bottle: bottle,
            prefixURL: discovered.prefixURL,
            exitCode: runOutcome?.exitCode ?? 0,
            cleanReap: runOutcome?.cleanReap ?? true,
            isInnoSetup: detectedInnoSetup,
            hasInnoextractTool: hasInnoextract,
            usedInnoextract: runOutcome?.usedInnoextract ?? false,
            newCandidates: discovered.candidates,
            allUserExecutables: discovered.candidates
        )
        showAllDriveCExecutables = true
    }

    private func selectCandidate(_ candidate: InstallerExecutableCandidate) {
        selectedExecutablePath = candidate.url.path
        let trimmedBottle = bottleName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBottle.isEmpty && displayTitle.isEmpty {
            displayTitle = trimmedBottle
        } else if displayTitle.isEmpty || runOutcome != nil {
            displayTitle = candidate.displayName
        }
        runLiveInspect(path: candidate.url.path, engineId: runOutcome?.bottle.engineId)
    }

    private func addSelectedGame(inBottle bottleId: UUID) {
        let exeURL = URL(fileURLWithPath: selectedExecutablePath.trimmingCharacters(in: .whitespacesAndNewlines))
        let resolvedTitle = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? exeURL.deletingPathExtension().lastPathComponent
            : displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let appId = Int(steamAppIdText.trimmingCharacters(in: .whitespacesAndNewlines))

        Task {
            await store.addGame(
                title: resolvedTitle,
                executableURL: exeURL,
                existingBottleId: bottleId,
                steamAppId: appId,
                ladderRung: ladderRung
            )
            dismiss()
        }
    }

    private func runLiveInspect(path: String, engineId: String?) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            previewMeta = nil
            previewRoute = nil
            inspectError = nil
            return
        }
        do {
            let res = try store.inspectPreview(executableURL: URL(fileURLWithPath: trimmed), engineId: engineId)
            previewMeta = res.metadata
            previewRoute = res.suggestedRoute
            inspectError = nil
        } catch {
            previewMeta = nil
            previewRoute = nil
            inspectError = error.localizedDescription
        }
    }

    private func deriveCleanBottleName(from url: URL) -> String {
        let raw = url.deletingPathExtension().lastPathComponent
        let stripped = raw
            .replacingOccurrences(of: "setup_", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "_setup", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "setup", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? raw : stripped
    }

    private func formatByteCount(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
