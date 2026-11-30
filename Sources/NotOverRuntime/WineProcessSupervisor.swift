import Darwin
import Foundation
import NotOverModels

public struct ActiveSessionInfo: Sendable, Equatable {
    public let gameId: UUID
    public let title: String
    public let pid: Int32
    public let pgid: Int32
    public let latestTelemetry: ProcessTelemetrySnapshot?

    public init(
        gameId: UUID,
        title: String,
        pid: Int32,
        pgid: Int32,
        latestTelemetry: ProcessTelemetrySnapshot?
    ) {
        self.gameId = gameId
        self.title = title
        self.pid = pid
        self.pgid = pgid
        self.latestTelemetry = latestTelemetry
    }
}

public actor WineProcessSupervisor {
    private struct TrackedSession {
        let plan: LaunchPlan
        let pid: pid_t
        let pgid: pid_t
        let startedAt: ContinuousClock.Instant
        let logBuffer: LogRingBuffer
        var latestTelemetry: ProcessTelemetrySnapshot?
        var stopRequested: Bool
    }

    private var activeSessions: [UUID: TrackedSession] = [:]
    private let telemetrySampler = MachTelemetrySampler()

    public init() {}

    public func activeSessionsSnapshot() -> [ActiveSessionInfo] {
        activeSessions.values.map {
            ActiveSessionInfo(
                gameId: $0.plan.gameId,
                title: $0.plan.title,
                pid: $0.pid,
                pgid: $0.pgid,
                latestTelemetry: $0.latestTelemetry
            )
        }
    }

    public func isRunning(gameId: UUID) -> Bool {
        activeSessions[gameId] != nil
    }

    public func stop(gameId: UUID) async {
        guard var session = activeSessions[gameId] else { return }
        session.stopRequested = true
        activeSessions[gameId] = session
        await session.logBuffer.append(
            source: .supervisor,
            line: "[STOP] Termination requested for PID \(session.pid) (PGID \(session.pgid))."
        )
        _ = await reapProcessGroup(
            pgid: session.pgid,
            wineserverURL: session.plan.wineserverExecutableURL,
            prefixURL: session.plan.prefixURL,
            environment: session.plan.environment,
            logBuffer: session.logBuffer
        )
    }

    public func execute(
        plan: LaunchPlan,
        logBuffer: LogRingBuffer = LogRingBuffer(),
        timeoutSeconds: Double? = nil,
        reaperGraceSeconds: Double = 2.5,
        onTelemetry: (@Sendable (ProcessTelemetrySnapshot) async -> Void)? = nil
    ) async throws -> ProcessExitSummary {
        try preparePreLaunchFilesystem(for: plan, logBuffer: logBuffer)

        let binaryPath = plan.wineExecutableURL.path
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw NotOverError.fileNotFound(path: binaryPath)
        }

        var stdoutPipe: [Int32] = [0, 0]
        var stderrPipe: [Int32] = [0, 0]
        guard pipe(&stdoutPipe) == 0 else {
            throw NotOverError.processSpawnFailed(binaryPath: binaryPath, errnoCode: errno)
        }
        guard pipe(&stderrPipe) == 0 else {
            close(stdoutPipe[0])
            close(stdoutPipe[1])
            throw NotOverError.processSpawnFailed(binaryPath: binaryPath, errnoCode: errno)
        }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }

        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        _ = plan.workingDirectoryURL.path.withCString { cwdPtr in
            posix_spawn_file_actions_addchdir(&fileActions, cwdPtr)
        }

        posix_spawn_file_actions_addclose(&fileActions, stdoutPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, stderrPipe[0])
        posix_spawn_file_actions_adddup2(&fileActions, stdoutPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, stderrPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&fileActions, stdoutPipe[1])
        posix_spawn_file_actions_addclose(&fileActions, stderrPipe[1])

        var fullArgs = [binaryPath]
        if plan.targetExecutableURL.path != binaryPath {
            fullArgs.append(plan.targetExecutableURL.path)
        }
        fullArgs.append(contentsOf: plan.arguments)

        let envStrings = plan.environment
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }

        let cArgs: [UnsafeMutablePointer<CChar>?] = fullArgs.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgs where ptr != nil { free(ptr) }
        }

        let cEnv: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cEnv where ptr != nil { free(ptr) }
        }

        let startedAt = ContinuousClock.now
        await logBuffer.append(
            source: .supervisor,
            line: "[SPAWN] \(fullArgs.joined(separator: " ")) (route=\(plan.graphicsRoute.backend.rawValue))"
        )

        var spawnedPid: pid_t = 0
        let spawnErr = binaryPath.withCString { execPtr in
            cArgs.withUnsafeBufferPointer { argsBuf in
                cEnv.withUnsafeBufferPointer { envBuf in
                    posix_spawn(
                        &spawnedPid,
                        execPtr,
                        &fileActions,
                        &attr,
                        argsBuf.baseAddress,
                        envBuf.baseAddress
                    )
                }
            }
        }

        close(stdoutPipe[1])
        close(stderrPipe[1])

        guard spawnErr == 0 else {
            close(stdoutPipe[0])
            close(stderrPipe[0])
            throw NotOverError.processSpawnFailed(binaryPath: binaryPath, errnoCode: spawnErr)
        }

        let pgid = spawnedPid
        activeSessions[plan.gameId] = TrackedSession(
            plan: plan,
            pid: spawnedPid,
            pgid: pgid,
            startedAt: startedAt,
            logBuffer: logBuffer,
            latestTelemetry: nil,
            stopRequested: false
        )

        let stdoutTask = Self.streamPipe(fd: stdoutPipe[0], source: .stdout, into: logBuffer)
        let stderrTask = Self.streamPipe(fd: stderrPipe[0], source: .stderr, into: logBuffer)

        var peakMb = 0.0
        var waitStatus: Int32 = 0
        var exited = false

        while !exited {
            if let sample = telemetrySampler.sample(
                pid: spawnedPid,
                startedAt: startedAt,
                previousPeakMb: peakMb
            ) {
                peakMb = sample.peakPhysicalFootprintMb
                if var tracked = activeSessions[plan.gameId] {
                    tracked.latestTelemetry = sample
                    activeSessions[plan.gameId] = tracked
                }
                if let onTelemetry {
                    await onTelemetry(sample)
                }
            }

            let waited = waitpid(spawnedPid, &waitStatus, WNOHANG)
            if waited == spawnedPid || (waited == -1 && errno == ECHILD) {
                exited = true
                break
            }

            if let timeoutSeconds {
                let elapsed = startedAt.duration(to: ContinuousClock.now)
                let secs = Double(elapsed.components.seconds) + (Double(elapsed.components.attoseconds) / 1e18)
                if secs >= timeoutSeconds {
                    await logBuffer.append(
                        source: .supervisor,
                        line: "[TIMEOUT] Exceeded \(String(format: "%.2f", timeoutSeconds))s budget; reaping PGID \(pgid)."
                    )
                    _ = kill(-pgid, SIGTERM)
                }
            }

            try? await Task.sleep(for: .milliseconds(100))
        }

        // Reap wineserver and lingering PGID children FIRST so inherited stdout/stderr pipe FDs close promptly
        let cleanReap = await reapProcessGroup(
            pgid: pgid,
            wineserverURL: plan.wineserverExecutableURL,
            prefixURL: plan.prefixURL,
            environment: plan.environment,
            graceSeconds: reaperGraceSeconds,
            logBuffer: logBuffer
        )

        _ = await stdoutTask.value
        _ = await stderrTask.value

        let duration = startedAt.duration(to: ContinuousClock.now)
        let wallMs = Int(duration.components.seconds * 1000)
            + Int(duration.components.attoseconds / 1_000_000_000_000_000)

        activeSessions.removeValue(forKey: plan.gameId)

        let exitCode: Int32
        let termSignal: Int32?
        if (waitStatus & 0x7f) == 0 {
            exitCode = (waitStatus >> 8) & 0xff
            termSignal = nil
        } else {
            let sig = waitStatus & 0x7f
            exitCode = 128 + sig
            termSignal = sig
        }

        await logBuffer.append(
            source: .supervisor,
            line: "[EXIT] code=\(exitCode) duration=\(wallMs)ms peakFootprint=\(String(format: "%.1f", peakMb))MB cleanReap=\(cleanReap)"
        )
        await logBuffer.finishAllStreams()

        return ProcessExitSummary(
            exitCode: exitCode,
            terminatedBySignal: termSignal,
            wallClockDurationMs: wallMs,
            peakFootprintMb: peakMb,
            reaperCleanShutdown: cleanReap,
            logFileURL: logBuffer.logFileURL
        )
    }

    public func reapPrefix(
        wineserverURL: URL,
        prefixURL: URL,
        baseEnvironment: [String: String] = [:]
    ) async -> Bool {
        await runWineserverKill(
            wineserverURL: wineserverURL,
            prefixURL: prefixURL,
            environment: baseEnvironment
        )
    }

    private func preparePreLaunchFilesystem(for plan: LaunchPlan, logBuffer: LogRingBuffer) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: plan.workingDirectoryURL, withIntermediateDirectories: true)

        for rule in plan.dllStagingRules {
            guard fm.fileExists(atPath: rule.sourceURL.path) else {
                throw NotOverError.fileNotFound(path: rule.sourceURL.path)
            }
            let destDir = plan.prefixURL.appendingPathComponent(rule.destinationSubdirectory)
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            let destFile = destDir.appendingPathComponent(rule.dllFileName)
            if fm.fileExists(atPath: destFile.path) {
                try fm.removeItem(at: destFile)
            }
            try fm.copyItem(at: rule.sourceURL, to: destFile)
        }

        if let appId = plan.steamAppIdToWrite {
            let appIdFile = plan.workingDirectoryURL.appendingPathComponent("steam_appid.txt")
            try "\(appId)\n".write(to: appIdFile, atomically: true, encoding: .utf8)
        }
    }

    private func reapProcessGroup(
        pgid: pid_t,
        wineserverURL: URL,
        prefixURL: URL,
        environment: [String: String],
        graceSeconds: Double = 2.5,
        logBuffer: LogRingBuffer
    ) async -> Bool {
        _ = await runWineserverKill(
            wineserverURL: wineserverURL,
            prefixURL: prefixURL,
            environment: environment
        )

        let graceTicks = max(1, Int((graceSeconds * 1000.0) / 50.0))
        for _ in 0..<graceTicks {
            if kill(-pgid, 0) != 0 && errno == ESRCH {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }

        await logBuffer.append(
            source: .supervisor,
            line: "[REAPER] Stray processes still active in PGID \(pgid); sending SIGTERM."
        )
        _ = kill(-pgid, SIGTERM)

        for _ in 0..<8 {
            if kill(-pgid, 0) != 0 && errno == ESRCH {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }

        await logBuffer.append(
            source: .supervisor,
            line: "[REAPER] Escalating SIGKILL to PGID \(pgid)."
        )
        _ = kill(-pgid, SIGKILL)
        try? await Task.sleep(for: .milliseconds(50))

        return (kill(-pgid, 0) != 0 && errno == ESRCH)
    }

    private func runWineserverKill(
        wineserverURL: URL,
        prefixURL: URL,
        environment: [String: String]
    ) async -> Bool {
        let path = wineserverURL.path
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return true
        }
        return await Task.detached {
            let proc = Process()
            proc.executableURL = wineserverURL
            proc.arguments = ["-k"]
            var env = environment
            env["WINEPREFIX"] = prefixURL.path
            proc.environment = env
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                return proc.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }

    private static func streamPipe(
        fd: Int32,
        source: LogStreamSource,
        into logBuffer: LogRingBuffer
    ) -> Task<Void, Never> {
        Task.detached {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var remainder = Data()
            while true {
                let chunk = (try? handle.read(upToCount: 4096)) ?? nil
                guard let chunk, !chunk.isEmpty else { break }
                remainder.append(chunk)
                while let newlineIndex = remainder.firstIndex(of: UInt8(ascii: "\n")) {
                    let lineData = remainder.subdata(in: 0..<newlineIndex)
                    remainder.removeSubrange(0...newlineIndex)
                    let text = String(decoding: lineData, as: UTF8.self)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
                    await logBuffer.append(source: source, line: text)
                }
            }
            if !remainder.isEmpty {
                let trailing = String(decoding: remainder, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !trailing.isEmpty {
                    await logBuffer.append(source: source, line: trailing)
                }
            }
        }
    }
}
