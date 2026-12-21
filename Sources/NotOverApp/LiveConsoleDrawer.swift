import AppKit
import SwiftUI
import NotOverModels

struct LiveConsoleContent: View {
    @Bindable var store: AppStore
    @State private var filterText: String = ""
    @State private var selectedSource: LogStreamSource?

    private var filteredEntries: [LogEntry] {
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.consoleEntries.filter { entry in
            if let selectedSource, entry.source != selectedSource {
                return false
            }
            guard !trimmed.isEmpty else { return true }
            return entry.line.localizedCaseInsensitiveContains(trimmed)
                || entry.source.rawValue.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Source", selection: $selectedSource) {
                    Text("All").tag(Optional<LogStreamSource>.none)
                    Text("Supervisor").tag(Optional(LogStreamSource.supervisor))
                    Text("Stdout").tag(Optional(LogStreamSource.stdout))
                    Text("Stderr").tag(Optional(LogStreamSource.stderr))
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 260)
                .help("Filter runtime logs by stream source")

                TextField("Filter logs...", text: $filterText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(minWidth: 160, maxWidth: 240)
                    .help("Filter console output by keyword or log source (supervisor, stdout, stderr)")

                Spacer()

                Text("\(filteredEntries.count) lines")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                Button("Copy") {
                    let text = filteredEntries
                        .map { "[\($0.source.rawValue.uppercased())] \($0.line)" }
                        .joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .controlSize(.small)
                .help("Copy all currently visible console lines to the clipboard")

                Button("Clear") {
                    store.consoleEntries.removeAll()
                }
                .controlSize(.small)
                .help("Clear the live console buffer")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.04))

            Divider()

            if filteredEntries.isEmpty {
                ContentUnavailableView(
                    "No Runtime Logs",
                    systemImage: "terminal",
                    description: Text("Launch a game, run an installer, or fetch a Steam depot to inspect live Wine output and QR logins.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(filteredEntries) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("[\(entry.source.rawValue.uppercased())]")
                                        .foregroundStyle(color(for: entry.source))
                                    Text(entry.line)
                                        .textSelection(.enabled)
                                }
                                .font(.system(size: 11, weight: .regular, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.id)
                            }
                        }
                        .padding(12)
                    }
                    .background(Color.black.opacity(0.9))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .onChange(of: store.consoleEntries.count) { _, _ in
                        if let lastId = filteredEntries.last?.id {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private func color(for source: LogStreamSource) -> Color {
        switch source {
        case .supervisor: return .cyan
        case .stdout: return .green
        case .stderr: return .orange
        }
    }
}

struct LiveConsoleDrawer: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    store.isConsoleExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: store.isConsoleExpanded ? "chevron.down" : "chevron.right")
                        Text("Live Runtime & QR Console (\(store.consoleEntries.count) lines)")
                            .font(.caption.monospaced().bold())
                    }
                }
                .buttonStyle(.plain)
                .help("Expand or collapse the live Wine runtime log and Steam QR console")

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))

            if store.isConsoleExpanded {
                LiveConsoleContent(store: store)
                    .frame(height: 190)
            }
        }
    }
}
