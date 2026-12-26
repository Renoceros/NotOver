import AppKit
import SwiftUI
import NotOverModels

/// Technical diagnostics tab combining active telemetry, PE binary inspection, and live logs.
struct DiagnosticsView: View {
    @Bindable var store: AppStore

    @State private var inspectedPath: String = ""
    @State private var inspectedMeta: PEMetadata?
    @State private var inspectedRoute: GraphicsRoute?
    @State private var inspectError: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                if !store.runningGameIds.isEmpty {
                    activeTelemetryStrip
                }

                peInspectorCard
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            LiveConsoleContent(store: store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var activeTelemetryStrip: some View {
        GroupBox("Active Wine Sessions (\(store.runningGameIds.count))") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(store.games.filter { store.runningGameIds.contains($0.gameId) }) { game in
                    HStack(spacing: 12) {
                        Text(game.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let sample = store.liveTelemetry[game.gameId] {
                            Text(
                                String(
                                    format: "PID %d · Footprint %.1f MB (Peak %.1f MB) · %.0fs",
                                    sample.pid,
                                    sample.physicalFootprintMb,
                                    sample.peakPhysicalFootprintMb,
                                    sample.elapsedSeconds
                                )
                            )
                            .font(.caption.monospaced())
                            .foregroundStyle(.green)
                        }

                        Spacer()

                        let isStopping = store.stoppingGameIds.contains(game.gameId)
                        Button(role: .destructive) {
                            store.stopGame(game)
                        } label: {
                            if isStopping {
                                HStack(spacing: 5) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text("Stopping...")
                                }
                            } else {
                                Label("Stop & Reap", systemImage: "stop.fill")
                            }
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(isStopping ? .orange : .red)
                        .disabled(isStopping)
                        .help(isStopping ? "Shutting down bottle and reaping Wine processes..." : "Terminate \(game.title) and reap wineserver processes")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private var peInspectorCard: some View {
        GroupBox("Quick PE Binary & Graphics Route Inspector") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Path to Windows .exe (or click Browse)", text: $inspectedPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .onChange(of: inspectedPath) { _, newValue in
                            inspect(path: newValue)
                        }
                        .help("Enter or browse to a Windows .exe to inspect static PE headers and auto graphics routing")

                    Button("Browse .exe...") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = false
                        panel.allowsMultipleSelection = false
                        panel.prompt = "Inspect"
                        if panel.runModal() == .OK, let url = panel.url {
                            inspectedPath = url.path
                            inspect(path: url.path)
                        }
                    }
                    .controlSize(.small)
                    .help("Pick a Windows executable in Finder to inspect its PE imports and runtime tags")

                    Button("Run test.exe Self-Test") {
                        store.runSelfTestHarness()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy || store.engines.isEmpty)
                    .help("Execute notover_test.exe in an isolated temporary bottle to verify DXMT, windowing, drive quarantine, and clean reap")
                }

                if let meta = inspectedMeta {
                    HStack(spacing: 16) {
                        Text("\(meta.machine.rawValue) (\(meta.is64Bit ? "64-bit" : "32-bit"))")
                        Text("APIs: \(meta.importedGraphicsApis.map(\.rawValue).joined(separator: ", "))")
                        Text("Tags: \(meta.detectedRuntimeTags.map(\.rawValue).joined(separator: ", "))")
                        if let route = inspectedRoute {
                            Text("Route: \(route.backend.rawValue) (ICD: \(route.vulkanIcd.rawValue))")
                                .foregroundStyle(.green)
                        }
                    }
                    .font(.caption.monospaced())
                    .lineLimit(2)
                    .truncationMode(.tail)
                } else if let err = inspectError {
                    Text(err)
                        .font(.caption.monospaced())
                        .foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private func inspect(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            inspectedMeta = nil
            inspectedRoute = nil
            inspectError = nil
            return
        }
        do {
            let result = try store.inspectPreview(executableURL: URL(fileURLWithPath: trimmed))
            inspectedMeta = result.metadata
            inspectedRoute = result.suggestedRoute
            inspectError = nil
        } catch {
            inspectedMeta = nil
            inspectedRoute = nil
            inspectError = error.localizedDescription
        }
    }
}
