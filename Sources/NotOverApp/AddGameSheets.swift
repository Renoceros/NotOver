import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NotOverModels

struct AddLocalExecutableSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore

    @State private var title: String = ""
    @State private var executablePath: String = ""
    @State private var steamAppIdText: String = ""
    @State private var ladderRung: Int = 1
    @State private var selectedEngineId: String = ""
    @State private var previewMeta: PEMetadata?
    @State private var previewRoute: GraphicsRoute?
    @State private var inspectError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Windows Executable (.exe)")
                .font(.title3.bold())

            Form {
                HStack {
                    TextField("Executable Path", text: $executablePath)
                        .font(.body.monospaced())
                        .onChange(of: executablePath) { _, newValue in
                            runLiveInspect(path: newValue)
                        }
                    Button("Browse...") {
                        chooseExecutable()
                    }
                    .help("Open Finder to pick a Windows .exe file")
                }

                TextField("Display Title", text: $title)

                TextField("Optional Steam AppID (e.g. 239030 for Papers, Please)", text: $steamAppIdText)

                Stepper("Validation Ladder Rung: \(ladderRung)", value: $ladderRung, in: 0...5)
                    .help("Assign a validation ladder rung (0 = Synthetic, 1 = MMMVP, 2 = 2D/WoW64, 3 = 3D DX11, 4 = AAA DX12, 5 = Steam Play)")

                if !store.engines.isEmpty {
                    Picker("Engine Bundle", selection: $selectedEngineId) {
                        Text("Default FOSS Engine").tag("")
                        ForEach(store.engines) { item in
                            Text(item.manifest.engineId).tag(item.id)
                        }
                    }
                    .help("Choose which installed FOSS Engine Bundle will power this game's bottle")
                }
            }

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
            } else if let err = inspectError {
                Text(err)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .help("Close without adding a game")
                Button("Provision Bottle & Add") {
                    let url = URL(fileURLWithPath: executablePath)
                    let resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? url.deletingPathExtension().lastPathComponent
                        : title
                    let appId = Int(steamAppIdText.trimmingCharacters(in: .whitespacesAndNewlines))
                    let eng = selectedEngineId.isEmpty ? nil : selectedEngineId
                    Task {
                        await store.addGame(
                            title: resolvedTitle,
                            executableURL: url,
                            engineId: eng,
                            steamAppId: appId,
                            ladderRung: ladderRung
                        )
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(previewMeta == nil || store.engines.isEmpty)
                .help("Clone a fresh isolated APFS bottle via clonefile(2) and register this executable in NotOver")
            }
        }
        .padding(20)
        .frame(width: 560)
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
            inspectError = nil
            return
        }
        do {
            let res = try store.inspectPreview(executableURL: URL(fileURLWithPath: trimmed))
            previewMeta = res.metadata
            previewRoute = res.suggestedRoute
            inspectError = nil
        } catch {
            previewMeta = nil
            previewRoute = nil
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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Install Windows Steam Depot (Zero-Bloat QR Flow)")
                .font(.title3.bold())

            Text("Downloads the Windows game depot directly into an isolated NotOver directory via open-source DepotDownloader (arm64). Your native macOS Steam installs remain completely untouched. Scan the QR code shown in the Live Console Drawer with your Steam Mobile App.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Form {
                TextField("Steam AppID", text: $appIdText)
                    .font(.body.monospaced())
                TextField("Game Title", text: $title)
                Stepper("Validation Ladder Rung: \(ladderRung)", value: $ladderRung, in: 1...5)
            }

            HStack {
                Button("Papers, Please (239030)") {
                    appIdText = "239030"
                    title = "Papers, Please"
                    ladderRung = 1
                }
                .buttonStyle(.bordered)
                .help("Fill in Steam AppID 239030 (Papers, Please — Rung 1 MMMVP)")

                Button("Overcooked! 2 (728880)") {
                    appIdText = "728880"
                    title = "Overcooked! 2"
                    ladderRung = 3
                }
                .buttonStyle(.bordered)
                .help("Fill in Steam AppID 728880 (Overcooked! 2 — Rung 3 3D Unity)")

                Spacer()

                Button("Cancel") { dismiss() }
                    .help("Close without downloading")

                Button("Start QR Download") {
                    if let appId = Int(appIdText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        store.installSteamWindowsDepot(
                            appId: appId,
                            title: title,
                            ladderRung: ladderRung
                        )
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(Int(appIdText.trimmingCharacters(in: .whitespacesAndNewlines)) == nil)
                .help("Start DepotDownloader and display a Steam Mobile App QR code in the Live Console Drawer")
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}
