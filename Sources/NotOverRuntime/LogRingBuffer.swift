import Foundation
import NotOverModels

public actor LogRingBuffer {
    private let capacity: Int
    private var entries: [LogEntry] = []
    private var subscribers: [UUID: AsyncStream<LogEntry>.Continuation] = [:]
    private let logFileHandle: FileHandle?
    public let logFileURL: URL?

    public init(capacity: Int = 4000, logFileURL: URL? = nil) {
        self.capacity = max(64, capacity)
        self.logFileURL = logFileURL

        if let logFileURL {
            let dirURL = logFileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: logFileURL.path) {
                FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
            }
            self.logFileHandle = try? FileHandle(forWritingTo: logFileURL)
            _ = try? self.logFileHandle?.seekToEnd()
        } else {
            self.logFileHandle = nil
        }
    }

    public func append(source: LogStreamSource, line: String) {
        let entry = LogEntry(source: source, line: line)
        if entries.count >= capacity {
            entries.removeFirst(entries.count - capacity + 1)
        }
        entries.append(entry)

        if let logFileHandle {
            let formatted = "[\(entry.source.rawValue.uppercased())] \(entry.line)\n"
            if let data = formatted.data(using: .utf8) {
                try? logFileHandle.write(contentsOf: data)
            }
        }

        for continuation in subscribers.values {
            continuation.yield(entry)
        }
    }

    public func snapshot() -> [LogEntry] {
        entries
    }

    public func subscribe() -> AsyncStream<LogEntry> {
        let id = UUID()
        let currentEntries = entries
        return AsyncStream { continuation in
            for existing in currentEntries {
                continuation.yield(existing)
            }
            self.registerSubscriber(id: id, continuation: continuation)
            continuation.onTermination = { _ in
                Task { await self.removeSubscriber(id: id) }
            }
        }
    }

    public func finishAllStreams() {
        for continuation in subscribers.values {
            continuation.finish()
        }
        subscribers.removeAll()
        try? logFileHandle?.close()
    }

    private func registerSubscriber(id: UUID, continuation: AsyncStream<LogEntry>.Continuation) {
        subscribers[id] = continuation
    }

    private func removeSubscriber(id: UUID) {
        subscribers.removeValue(forKey: id)
    }
}
