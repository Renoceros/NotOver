import AppKit
import SwiftUI
import UniformTypeIdentifiers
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Active Wine Sessions (\(store.runningGameIds.count))", systemImage: "waveform.path.ecg")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            VStack(spacing: 8) {
                ForEach(store.games.filter { store.runningGameIds.contains($0.gameId) }) { game in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(store.stoppingGameIds.contains(game.gameId) ? Color.orange : Color.green)
                            .frame(width: 8, height: 8)

                        Text(game.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let sample = store.liveTelemetry[game.gameId] {
                            HStack(spacing: 6) {
                                DiagnosticPill(text: "PID \(sample.pid)")
                                DiagnosticPill(text: String(format: "%.1f MB", sample.physicalFootprintMb))
                                DiagnosticPill(text: String(format: "Peak %.1f MB", sample.peakPhysicalFootprintMb))
                                DiagnosticPill(text: String(format: "%.0fs", sample.elapsedSeconds))
                            }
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
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.green.opacity(0.32), lineWidth: 1)
        )
    }

    private var peInspectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Quick PE Binary & Graphics Route Inspector", systemImage: "doc.viewfinder")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Drop .exe here")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField("Path to Windows .exe (or drop / Browse)", text: $inspectedPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                    .onChange(of: inspectedPath) { _, newValue in
                        inspect(path: newValue)
                    }
                    .help("Enter, drop, or browse to a Windows .exe to inspect static PE headers and auto graphics routing")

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
                HStack(spacing: 8) {
                    DiagnosticPill(text: "\(meta.machine.rawValue) (\(meta.is64Bit ? "64-bit" : "32-bit"))")
                    DiagnosticPill(text: "APIs: \(meta.importedGraphicsApis.map(\.rawValue).joined(separator: ", "))")
                    if !meta.detectedRuntimeTags.isEmpty {
                        DiagnosticPill(text: "Tags: \(meta.detectedRuntimeTags.map(\.rawValue).joined(separator: ", "))")
                    }
                    if let route = inspectedRoute {
                        DiagnosticPill(
                            text: "Route: \(route.backend.rawValue) (\(route.vulkanIcd.rawValue))",
                            tint: .green
                        )
                    }
                }
            } else if let err = inspectError {
                Text(err)
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    inspectedPath = url.path
                    inspect(path: url.path)
                }
            }
            return true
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

private struct DiagnosticPill: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.monospaced())
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint == .secondary ? Color.primary.opacity(0.07) : tint.opacity(0.15), in: Capsule())
            .foregroundStyle(tint == .secondary ? .primary : tint)
    }
}
