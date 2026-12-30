import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverCore
import NotOverModels

struct AddLocalExecutableSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore

    @State private var title: String = ""
    @State private var executablePath: String = ""
    @State private var steamAppIdText: String = ""
    @State private var ladderRung: Int = 1
    @State private var selectedEngineId: String = ""
    @State private var selectedBottleId: String = ""
    @State private var previewMeta: PEMetadata?
    @State private var previewRoute: GraphicsRoute?
    @State private var detectedSidecar: NotOverRecipe?
    @State private var applySidecar: Bool = true
    @State private var inspectError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Windows Executable (.exe)")
                .font(.title3.bold())

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("Executable")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    HStack(spacing: 8) {
                        TextField("", text: $executablePath, prompt: Text("/path/to/game.exe"))
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                            .onChange(of: executablePath) { _, newValue in
                                runLiveInspect(path: newValue)
                            }
                        if let bottleUUID = UUID(uuidString: selectedBottleId),
                           let candidates = store.discoverBottleExecutables(bottleId: bottleUUID)?.candidates,
                           !candidates.isEmpty {
                            Menu("From Bottle") {
                                ForEach(candidates) { candidate in
                                    Button(candidate.relativePath) {
                                        executablePath = candidate.url.path
                                        if title.isEmpty {
                                            title = candidate.url.deletingPathExtension().lastPathComponent
                                        }
                                        runLiveInspect(path: candidate.url.path)
                                    }
                                }
                            }
                            .fixedSize()
                            .help("Pick an installed .exe directly from the selected bottle's drive_c")
                        }
                        Button("Browse...") {
                            chooseExecutable()
                        }
                        .fixedSize()
                        .help("Open Finder to pick a Windows .exe file")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Display Title")
                        .foregroundStyle(.secondary)
                    TextField("", text: $title, prompt: Text("Game display name"))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Steam AppID")
                        .foregroundStyle(.secondary)
                    TextField("", text: $steamAppIdText, prompt: Text("Optional (e.g. 239030 for Papers, Please)"))
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Ladder Rung")
                        .foregroundStyle(.secondary)
                    Stepper("Rung \(ladderRung)", value: $ladderRung, in: 0...5)
                        .help("Assign a validation ladder rung (0 = Synthetic, 1 = MMMVP, 2 = 2D/WoW64, 3 = 3D DX11, 4 = AAA DX12, 5 = Steam Play)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !store.bottles.isEmpty {
                    GridRow {
                        Text("Bottle")
                            .foregroundStyle(.secondary)
                        Picker("", selection: $selectedBottleId) {
                            Text("Provision New Bottle (APFS Clone)").tag("")
                            ForEach(store.bottles) { bottle in
                                Text("Reuse: \(bottle.displayName)").tag(bottle.bottleId.uuidString)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help("Reuse an existing bottle (auto-selected when the executable is already inside a bottle prefix) or clone a fresh bottle")
                    }
                }

                if selectedBottleId.isEmpty && !store.engines.isEmpty {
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
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help("Choose which installed FOSS Engine Bundle will power this game's bottle")
                    }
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

                if let sidecar = detectedSidecar {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.badge.gearshape.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sidecar Recipe Detected: \(sidecar.title)")
                                .font(.caption.bold())
                            Text("\(sidecar.launchConfig.graphicsRoute.backend.displayLabel) · \(sidecar.bottleTemplate.displayConfig.retinaMode ? "Retina" : "Standard") \(sidecar.bottleTemplate.displayConfig.dpi) DPI")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Apply", isOn: $applySidecar)
                            .labelsHidden()
                            .help("Automatically apply the sidecar notover-recipe.json settings beside this executable")
                    }
                    .padding(10)
                    .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }
            } else if let err = inspectError {
                Text(err)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .help("Close without adding a game")
                Button(selectedBottleId.isEmpty ? "Provision Bottle & Add" : "Add to Bottle") {
                    let url = URL(fileURLWithPath: executablePath)
                    let resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? url.deletingPathExtension().lastPathComponent
                        : title
                    let appId = Int(steamAppIdText.trimmingCharacters(in: .whitespacesAndNewlines))
                    let eng = selectedEngineId.isEmpty ? nil : selectedEngineId
                    let existingBottle = UUID(uuidString: selectedBottleId)
                    let effectiveRecipe = applySidecar ? detectedSidecar : nil
                    let siblingIconURL = URL(fileURLWithPath: executablePath)
                        .deletingLastPathComponent()
                        .appendingPathComponent("icon.png", isDirectory: false)
                    let sidecarIconData = (effectiveRecipe != nil) ? (try? Data(contentsOf: siblingIconURL)) : nil
                    Task {
                        await store.addGame(
                            title: resolvedTitle,
                            executableURL: url,
                            engineId: eng,
                            existingBottleId: existingBottle,
                            steamAppId: appId,
                            ladderRung: ladderRung,
                            recipe: effectiveRecipe,
                            iconData: sidecarIconData
                        )
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(previewMeta == nil || store.engines.isEmpty)
                .help("Clone a fresh isolated APFS bottle via clonefile(2) and register this executable in NotOver")
            }
        }
        .padding(24)
        .frame(width: 580)
    }

    private func chooseExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select .exe"
        if panel.runModal() == .OK, let url = panel.url {
            executablePath = url.path
            if title.isEmpty {
                title = url.deletingPathExtension().lastPathComponent
            }
            runLiveInspect(path: url.path)
        }
    }

    private func runLiveInspect(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            previewMeta = nil
            previewRoute = nil
            detectedSidecar = nil
            inspectError = nil
            return
        }
        do {
            let cleanExePath = URL(fileURLWithPath: trimmed).standardizedFileURL.path
            if let prefixMatch = store.bottles.first(where: { bottle in
                let prefixPath = store.paths.bottlesDirURL
                    .appendingPathComponent(bottle.bottleId.uuidString, isDirectory: true)
                    .appendingPathComponent("prefix", isDirectory: true)
                    .standardizedFileURL.path
                return cleanExePath.hasPrefix(prefixPath + "/")
            }) {
                selectedBottleId = prefixMatch.bottleId.uuidString
            } else {
                let mappedMatches = store.bottles.filter { bottle in
                    bottle.driveMappings?.values.contains { mappedHost in
                        let stdMapped = URL(fileURLWithPath: mappedHost).standardizedFileURL.path
                        let normalized = stdMapped.hasSuffix("/") ? stdMapped : "\(stdMapped)/"
                        return cleanExePath.hasPrefix(normalized)
                    } ?? false
                }
                if mappedMatches.count == 1 {
                    selectedBottleId = mappedMatches[0].bottleId.uuidString
                }
            }

            let res = try store.inspectPreview(executableURL: URL(fileURLWithPath: trimmed))
            previewMeta = res.metadata
            previewRoute = res.suggestedRoute
            detectedSidecar = res.sidecarRecipe
            if let sidecar = res.sidecarRecipe {
                if title.isEmpty || title == URL(fileURLWithPath: trimmed).deletingPathExtension().lastPathComponent {
                    title = sidecar.title
                }
                if let appId = sidecar.acquisition.steamAppId, steamAppIdText.isEmpty {
                    steamAppIdText = String(appId)
                }
                ladderRung = sidecar.ladderRung
                if let prefEngine = sidecar.bottleTemplate.preferredEngineId,
                   store.engines.contains(where: { $0.id == prefEngine }) {
                    selectedEngineId = prefEngine
                }
            }
            inspectError = nil
        } catch {
            previewMeta = nil
            previewRoute = nil
            detectedSidecar = nil
            inspectError = error.localizedDescription
        }
    }
}

struct InstallSteamDepotSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore

    @State private var appIdText: String = "239030"
    @State private var title: String = "Papers, Please"
    @State private var ladderRung: Int = 1
    @State private var selectedBottleId: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Install Windows Steam Depot (Zero-Bloat QR Flow)")
                .font(.title3.bold())

            Text("Downloads the Windows game depot directly into an isolated bottle's drive_c/Games/ folder via open-source DepotDownloader (arm64). Your native macOS Steam installs remain completely untouched. Scan the QR code shown in the Live Console Drawer with your Steam Mobile App.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("Steam AppID")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    TextField("", text: $appIdText, prompt: Text("e.g. 239030"))
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Game Title")
                        .foregroundStyle(.secondary)
                    TextField("", text: $title, prompt: Text("Display title in library"))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Target Bottle")
                        .foregroundStyle(.secondary)
                    Picker("", selection: $selectedBottleId) {
                        Text("Create New Isolated Bottle").tag("")
                        ForEach(store.bottles) { bottle in
                            Text("\(bottle.displayName) (\(bottle.engineId))").tag(bottle.bottleId.uuidString)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("Save Steam game files directly into a new bottle's drive_c or share an existing bottle")
                }
                GridRow {
                    Text("Ladder Rung")
                        .foregroundStyle(.secondary)
                    Stepper("Rung \(ladderRung)", value: $ladderRung, in: 1...5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    Text("Quick Presets")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Papers, Please (239030)") {
                            appIdText = "239030"
                            title = "Papers, Please"
                            ladderRung = 1
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Fill in Steam AppID 239030 (Papers, Please — Rung 1 MMMVP)")

                        Button("Overcooked! 2 (728880)") {
                            appIdText = "728880"
                            title = "Overcooked! 2"
                            ladderRung = 3
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Fill in Steam AppID 728880 (Overcooked! 2 — Rung 3 3D Unity)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Spacer()

                Button("Cancel") { dismiss() }
                    .help("Close without downloading")

                Button("Start QR Download") {
                    if let appId = Int(appIdText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        store.installSteamWindowsDepot(
                            appId: appId,
                            title: title,
                            ladderRung: ladderRung,
                            existingBottleId: UUID(uuidString: selectedBottleId)
                        )
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(Int(appIdText.trimmingCharacters(in: .whitespacesAndNewlines)) == nil)
                .help("Start DepotDownloader and display a Steam Mobile App QR code in the Live Console Drawer")
            }
        }
        .padding(24)
        .frame(width: 580)
    }
}
