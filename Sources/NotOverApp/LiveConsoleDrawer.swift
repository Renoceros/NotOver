import AppKit
import SwiftUI
import NotOverModels

struct LiveConsoleContent: View {
    @Bindable var store: AppStore
    @State private var filterText: String = ""
    @State private var selectedSource: LogStreamSource?
    @State private var autoScrollEnabled: Bool = true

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
                .fixedSize()
                .help("Filter runtime logs by stream source")

                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Filter logs...", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(.caption)
                    if !filterText.isEmpty {
                        Button {
                            filterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(minWidth: 160, maxWidth: 240)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .help("Filter console output by keyword or log source")

                Spacer()

                Text("\(filteredEntries.count) lines")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .foregroundStyle(.secondary)

                Toggle(isOn: $autoScrollEnabled) {
                    Label("Follow", systemImage: "arrow.down.to.line")
                        .font(.caption)
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Automatically scroll to newest log lines")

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
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(filteredEntries) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(shortTag(for: entry.source))
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(color(for: entry.source))
                                        .frame(width: 36, alignment: .center)
                                        .padding(.vertical, 1)
                                        .background(color(for: entry.source).opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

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
                    .background(Color(red: 0.05, green: 0.06, blue: 0.08))
                    .foregroundStyle(Color.white.opacity(0.90))
                    .onChange(of: store.consoleEntries.count) { _, _ in
                        if autoScrollEnabled, let lastId = filteredEntries.last?.id {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private func shortTag(for source: LogStreamSource) -> String {
        switch source {
        case .supervisor: return "SUP"
        case .stdout: return "OUT"
        case .stderr: return "ERR"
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
