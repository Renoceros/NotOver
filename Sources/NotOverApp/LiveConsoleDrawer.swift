import AppKit
import SwiftUI
import NotOverModels

struct LiveConsoleDrawer: View {
    @Bindable var store: AppStore
    @State private var filterText: String = ""

    private var filteredEntries: [LogEntry] {
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return store.consoleEntries }
        return store.consoleEntries.filter {
            $0.line.localizedCaseInsensitiveContains(trimmed)
                || $0.source.rawValue.localizedCaseInsensitiveContains(trimmed)
        }
    }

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

                if store.isConsoleExpanded {
                    TextField("Filter logs...", text: $filterText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 180)
                        .help("Filter console output by keyword or log source (supervisor, stdout, stderr)")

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
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))

            if store.isConsoleExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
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
                        .padding(10)
                    }
                    .frame(height: 190)
                    .background(Color.black.opacity(0.88))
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
