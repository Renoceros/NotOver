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
        var stopReapCompleted: Bool
    }

    private final class ActivityAssertion: @unchecked Sendable {
        private var token: (any NSObjectProtocol)?
        init(reason: String, keepDisplayAwake: Bool = false) {
            let options: ProcessInfo.ActivityOptions = keepDisplayAwake
                ? [.userInitiated, .idleDisplaySleepDisabled]
                : [.userInitiatedAllowingIdleSystemSleep]
            self.token = ProcessInfo.processInfo.beginActivity(
                options: options,
                reason: reason
            )
        }
        func end() {
            if let token {
                ProcessInfo.processInfo.endActivity(token)
                self.token = nil
            }
        }
        deinit {
            end()
        }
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
        guard !session.stopRequested else { return }
        session.stopRequested = true
        activeSessions[gameId] = session
        await session.logBuffer.append(
            source: .supervisor,
            line: "[STOP] Termination requested for PID \(session.pid) (PGID \(session.pgid))."
        )
        let clean = await reapProcessGroup(
            pgid: session.pgid,
            wineserverURL: session.plan.wineserverExecutableURL,
            prefixURL: session.plan.prefixURL,
            environment: session.plan.environment,
            graceSeconds: 1.0,
            logBuffer: session.logBuffer
        )
        if var updated = activeSessions[gameId] {
            updated.stopReapCompleted = clean
            activeSessions[gameId] = updated
        }
    }

    public func execute(
        plan: LaunchPlan,
        logBuffer: LogRingBuffer = LogRingBuffer(),
        timeoutSeconds: Double? = nil,
        reaperGraceSeconds: Double = 2.5,
        waitForPrefixChildren: Bool? = nil,
        onTelemetry: (@Sendable (ProcessTelemetrySnapshot) async -> Void)? = nil
    ) async throws -> ProcessExitSummary {
        let keepAwake = plan.environment["NOTOVER_KEEP_DISPLAY_AWAKE"] == "1"
        let activity = ActivityAssertion(
            reason: "Supervising Wine session for \(plan.title)",
            keepDisplayAwake: keepAwake
        )
        defer { activity.end() }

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
            fullArgs.append(plan.windowsExecutablePath ?? plan.targetExecutableURL.path)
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
            stopRequested: false,
            stopReapCompleted: false
        )

        let stdoutTask = Self.streamPipe(fd: stdoutPipe[0], source: .stdout, into: logBuffer)
        let stderrTask = Self.streamPipe(fd: stderrPipe[0], source: .stderr, into: logBuffer)

        var peakMb = 0.0
        var waitStatus: Int32 = 0
        var rootExited = false
        var timeoutTriggeredAt: ContinuousClock.Instant? = nil
        var timeoutEscalatedKill = false

        while !rootExited {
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
                rootExited = true
                break
            }

            (timeoutTriggeredAt, timeoutEscalatedKill) = await checkAndApplyTimeoutIfNeeded(
                timeoutSeconds: timeoutSeconds,
                startedAt: startedAt,
                timeoutTriggeredAt: timeoutTriggeredAt,
                timeoutEscalatedKill: timeoutEscalatedKill,
                pgid: pgid,
                plan: plan,
                logBuffer: logBuffer
            )

            try? await Task.sleep(for: .milliseconds(100))
        }

        let (rootExitCode, rootTermSignal) = Self.decodeWaitStatus(waitStatus)
        let shouldWaitForChainedChildren = waitForPrefixChildren
            ?? FileManager.default.isExecutableFile(atPath: plan.wineserverExecutableURL.path)
        let stopAlreadyRequested = (activeSessions[plan.gameId]?.stopRequested == true) || (timeoutTriggeredAt != nil)

        if shouldWaitForChainedChildren && !stopAlreadyRequested && rootTermSignal == nil && rootExitCode == 0 {
            let targetExeName = plan.targetExecutableURL.lastPathComponent
            var activeChildren = Self.discoverActivePrefixApplications(
                prefixURL: plan.prefixURL,
                excludingPid: spawnedPid,
                targetExecutableName: targetExeName
            )
            if activeChildren.isEmpty {
                // Brief grace poll for a bootstrapper finishing CreateProcess + exit handoff.
                for _ in 0..<2 where activeChildren.isEmpty {
                    try? await Task.sleep(for: .milliseconds(50))
                    activeChildren = Self.discoverActivePrefixApplications(
                        prefixURL: plan.prefixURL,
                        excludingPid: spawnedPid,
                        targetExecutableName: targetExeName
                    )
                }
            }

            if !activeChildren.isEmpty {
                let childSummary = activeChildren.prefix(4).map { "\($0.displayExeName)(\($0.pid))" }.joined(separator: ", ")
                await logBuffer.append(
                    source: .supervisor,
                    line: "[HANDOFF] Root PID \(spawnedPid) exited cleanly; supervising \(activeChildren.count) chained Wine process(es): \(childSummary)"
                )

                while !activeChildren.isEmpty {
                    if activeSessions[plan.gameId]?.stopRequested == true {
                        break
                    }

                    if let childSample = sampleChainedChildrenTelemetry(
                        children: activeChildren,
                        startedAt: startedAt,
                        previousPeakMb: peakMb
                    ) {
                        peakMb = childSample.peakPhysicalFootprintMb
                        if var tracked = activeSessions[plan.gameId] {
                            tracked.latestTelemetry = childSample
                            activeSessions[plan.gameId] = tracked
                        }
                        if let onTelemetry {
                            await onTelemetry(childSample)
                        }
                    }

                    (timeoutTriggeredAt, timeoutEscalatedKill) = await checkAndApplyTimeoutIfNeeded(
                        timeoutSeconds: timeoutSeconds,
                        startedAt: startedAt,
                        timeoutTriggeredAt: timeoutTriggeredAt,
                        timeoutEscalatedKill: timeoutEscalatedKill,
                        pgid: pgid,
                        plan: plan,
                        logBuffer: logBuffer
                    )
                    if timeoutEscalatedKill {
                        break
                    }

                    try? await Task.sleep(for: .milliseconds(150))
                    activeChildren = Self.discoverActivePrefixApplications(
                        prefixURL: plan.prefixURL,
                        excludingPid: spawnedPid,
                        targetExecutableName: targetExeName
                    )
                }
            }
        }

        // Reap wineserver and lingering prefix/PGID children FIRST so inherited stdout/stderr pipe FDs close promptly
        var cleanReap: Bool
        if activeSessions[plan.gameId]?.stopReapCompleted == true,
           Self.inspectProcessesInPrefix(plan.prefixURL.path).isEmpty {
            cleanReap = true
        } else {
            cleanReap = await reapProcessGroup(
                pgid: pgid,
                wineserverURL: plan.wineserverExecutableURL,
                prefixURL: plan.prefixURL,
                environment: plan.environment,
                graceSeconds: reaperGraceSeconds,
                logBuffer: logBuffer
            )
        }

        let drained = await Self.awaitPipesWithTimeout(stdoutTask: stdoutTask, stderrTask: stderrTask, seconds: 0.6)
        if !drained {
            // Detached Wine service processes (e.g. winedevice.exe) inherited pipe FDs in another PGID.
            _ = Self.signalProcessesMatchingPrefix(plan.prefixURL.path, signal: SIGKILL)
            let drainedAfterReap = await Self.awaitPipesWithTimeout(stdoutTask: stdoutTask, stderrTask: stderrTask, seconds: 0.6)
            if !drainedAfterReap {
                stdoutTask.cancel()
                stderrTask.cancel()
                cleanReap = false
            }
        }

        let duration = startedAt.duration(to: ContinuousClock.now)
        let wallMs = Int(duration.components.seconds * 1000)
            + Int(duration.components.attoseconds / 1_000_000_000_000_000)

        activeSessions.removeValue(forKey: plan.gameId)

        let exitCode = rootExitCode
        let termSignal = rootTermSignal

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
            timedOut: (timeoutTriggeredAt != nil),
            logFileURL: logBuffer.logFileURL
        )
    }

    @discardableResult
    public func reapPrefix(
        wineserverURL: URL,
        prefixURL: URL,
        baseEnvironment: [String: String] = [:],
        graceSeconds: Double = 1.5,
        logBuffer: LogRingBuffer = LogRingBuffer()
    ) async -> Bool {
        await reapProcessGroup(
            pgid: 0,
            wineserverURL: wineserverURL,
            prefixURL: prefixURL,
            environment: baseEnvironment,
            graceSeconds: graceSeconds,
            logBuffer: logBuffer
        )
    }

    /// Reaps orphaned processes still bound to `prefixURL` when no tracked session owns it.
    @discardableResult
    public func reapOrphanedPrefixIfIdle(
        wineserverURL: URL,
        prefixURL: URL,
        baseEnvironment: [String: String] = [:]
    ) async -> Bool {
        let targetStd = prefixURL.standardizedFileURL.path
        let isTracked = activeSessions.values.contains {
            $0.plan.prefixURL.standardizedFileURL.path == targetStd
        }
        guard !isTracked else { return true }
        guard !Self.inspectProcessesInPrefix(prefixURL.path).isEmpty else { return true }
        return await reapPrefix(
            wineserverURL: wineserverURL,
            prefixURL: prefixURL,
            baseEnvironment: baseEnvironment,
            graceSeconds: 1.0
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
            let pgidAlive = pgid > 0 && (kill(-pgid, 0) == 0 || errno != ESRCH)
            let prefixAlive = !Self.inspectProcessesInPrefix(prefixURL.path).isEmpty
            if !pgidAlive && !prefixAlive {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }

        await logBuffer.append(
            source: .supervisor,
            line: "[REAPER] Stray processes still active in PGID \(pgid) / prefix; sending SIGTERM."
        )
        if pgid > 0 {
            _ = kill(-pgid, SIGTERM)
        }
        _ = Self.signalProcessesMatchingPrefix(prefixURL.path, signal: SIGTERM)

        for _ in 0..<8 {
            let pgidAlive = pgid > 0 && (kill(-pgid, 0) == 0 || errno != ESRCH)
            let prefixAlive = !Self.inspectProcessesInPrefix(prefixURL.path).isEmpty
            if !pgidAlive && !prefixAlive {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }

        await logBuffer.append(
            source: .supervisor,
            line: "[REAPER] Escalating SIGKILL to PGID \(pgid) and prefix processes."
        )
        _ = await runWineserverKill(
            wineserverURL: wineserverURL,
            prefixURL: prefixURL,
            environment: environment,
            forceKill9: true
        )
        if pgid > 0 {
            _ = kill(-pgid, SIGKILL)
        }
        _ = Self.signalProcessesMatchingPrefix(prefixURL.path, signal: SIGKILL)

        // Allow kernel teardown for large Chromium/Wine helper address spaces before final check.
        for _ in 0..<20 {
            let pgidGone = pgid <= 0 || (kill(-pgid, 0) != 0 && errno == ESRCH)
            let prefixGone = Self.inspectProcessesInPrefix(prefixURL.path).isEmpty
            if pgidGone && prefixGone {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }

        let pgidGone = pgid <= 0 || (kill(-pgid, 0) != 0 && errno == ESRCH)
        let prefixGone = Self.inspectProcessesInPrefix(prefixURL.path).isEmpty
        return pgidGone && prefixGone
    }

    private func checkAndApplyTimeoutIfNeeded(
        timeoutSeconds: Double?,
        startedAt: ContinuousClock.Instant,
        timeoutTriggeredAt: ContinuousClock.Instant?,
        timeoutEscalatedKill: Bool,
        pgid: pid_t,
        plan: LaunchPlan,
        logBuffer: LogRingBuffer
    ) async -> (ContinuousClock.Instant?, Bool) {
        guard let timeoutSeconds else {
            return (timeoutTriggeredAt, timeoutEscalatedKill)
        }
        let elapsed = startedAt.duration(to: ContinuousClock.now)
        let secs = Double(elapsed.components.seconds) + (Double(elapsed.components.attoseconds) / 1e18)
        guard secs >= timeoutSeconds else {
            return (timeoutTriggeredAt, timeoutEscalatedKill)
        }

        if let triggered = timeoutTriggeredAt {
            let sinceTrigger = triggered.duration(to: ContinuousClock.now)
            let triggerSecs = Double(sinceTrigger.components.seconds) + (Double(sinceTrigger.components.attoseconds) / 1e18)
            if !timeoutEscalatedKill && triggerSecs >= 1.5 {
                _ = kill(-pgid, SIGKILL)
                _ = Self.signalProcessesMatchingPrefix(plan.prefixURL.path, signal: SIGKILL)
                return (timeoutTriggeredAt, true)
            }
            return (timeoutTriggeredAt, timeoutEscalatedKill)
        } else {
            let now = ContinuousClock.now
            await logBuffer.append(
                source: .supervisor,
                line: "[TIMEOUT] Exceeded \(String(format: "%.2f", timeoutSeconds))s budget; stopping Wine session (PGID \(pgid))."
            )
            _ = await runWineserverKill(
                wineserverURL: plan.wineserverExecutableURL,
                prefixURL: plan.prefixURL,
                environment: plan.environment
            )
            _ = kill(-pgid, SIGTERM)
            _ = Self.signalProcessesMatchingPrefix(plan.prefixURL.path, signal: SIGTERM)
            return (now, false)
        }
    }

    private func sampleChainedChildrenTelemetry(
        children: [PrefixProcessInfo],
        startedAt: ContinuousClock.Instant,
        previousPeakMb: Double
    ) -> ProcessTelemetrySnapshot? {
        guard let primary = children.min(by: { $0.pid < $1.pid }) else { return nil }
        var totalFootprintMb = 0.0
        var totalUserCpu = 0.0
        var totalSysCpu = 0.0
        var anySampled = false

        for child in children {
            if let sample = telemetrySampler.sample(pid: child.pid, startedAt: startedAt, previousPeakMb: 0.0) {
                totalFootprintMb += sample.physicalFootprintMb
                totalUserCpu += sample.userCpuSeconds
                totalSysCpu += sample.systemCpuSeconds
                anySampled = true
            }
        }
        guard anySampled else { return nil }

        let elapsed = startedAt.duration(to: ContinuousClock.now)
        let elapsedSeconds = Double(elapsed.components.seconds)
            + (Double(elapsed.components.attoseconds) / 1e18)

        return ProcessTelemetrySnapshot(
            pid: primary.pid,
            elapsedSeconds: elapsedSeconds,
            physicalFootprintMb: totalFootprintMb,
            peakPhysicalFootprintMb: max(previousPeakMb, totalFootprintMb),
            userCpuSeconds: totalUserCpu,
            systemCpuSeconds: totalSysCpu
        )
    }

    private static func decodeWaitStatus(_ waitStatus: Int32) -> (exitCode: Int32, termSignal: Int32?) {
        if (waitStatus & 0x7f) == 0 {
            return ((waitStatus >> 8) & 0xff, nil)
        } else {
            let sig = waitStatus & 0x7f
            return (128 + sig, sig)
        }
    }

    private func runWineserverKill(
        wineserverURL: URL,
        prefixURL: URL,
        environment: [String: String],
        forceKill9: Bool = false
    ) async -> Bool {
        let path = wineserverURL.path
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return true
        }
        return await Task.detached {
            let proc = Process()
            proc.executableURL = wineserverURL
            proc.arguments = [forceKill9 ? "-k9" : "-k"]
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

    private static func awaitPipesWithTimeout(
        stdoutTask: Task<Void, Never>,
        stderrTask: Task<Void, Never>,
        seconds: Double
    ) async -> Bool {
        final class PipeCompletionState: @unchecked Sendable {
            private let lock = NSLock()
            private var doneCount = 0
            func markDone() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                doneCount += 1
                return doneCount >= 2
            }
            func isAllDone() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                return doneCount >= 2
            }
        }

        let state = PipeCompletionState()
        Task.detached {
            _ = await stdoutTask.value
            _ = state.markDone()
        }
        Task.detached {
            _ = await stderrTask.value
            _ = state.markDone()
        }

        let ticks = max(1, Int((seconds * 1000.0) / 50.0))
        for _ in 0..<ticks {
            if state.isAllDone() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return state.isAllDone()
    }

    private struct PrefixProcessInfo: Sendable {
        let pid: pid_t
        let execPath: String
        let firstArg: String

        var displayExeName: String {
            let candidate = firstArg.isEmpty ? execPath : firstArg
            return candidate
                .split(whereSeparator: { $0 == "\\" || $0 == "/" })
                .last
                .map(String.init) ?? candidate
        }
    }

    private static let wineInfrastructureExes: Set<String> = [
        "services.exe",
        "winedevice.exe",
        "plugplay.exe",
        "svchost.exe",
        "lsass.exe",
        "rpcss.exe",
        "conhost.exe",
        "explorer.exe",
        "winemenubuilder.exe",
        "winedbg.exe",
        "spoolsv.exe",
        "wineboot.exe"
    ]

    private static func discoverActivePrefixApplications(
        prefixURL: URL,
        excludingPid: pid_t,
        targetExecutableName: String
    ) -> [PrefixProcessInfo] {
        let normalizedTarget = targetExecutableName.lowercased()
        return inspectProcessesInPrefix(prefixURL.path).filter { proc in
            if proc.pid == excludingPid { return false }
            let execBase = URL(fileURLWithPath: proc.execPath).lastPathComponent.lowercased()
            if execBase == "wineserver" { return false }
            let exeName = proc.displayExeName.lowercased()
            if wineInfrastructureExes.contains(exeName) && exeName != normalizedTarget {
                return false
            }
            return true
        }
    }

    private static func signalProcessesMatchingPrefix(_ prefixPath: String, signal: Int32) -> Int {
        var signaled = 0
        for proc in inspectProcessesInPrefix(prefixPath) {
            if kill(proc.pid, signal) == 0 {
                signaled += 1
            }
        }
        return signaled
    }

    private static func inspectProcessesInPrefix(_ prefixPath: String) -> [PrefixProcessInfo] {
        let rawURL = URL(fileURLWithPath: prefixPath)
        let standardized = rawURL.standardizedFileURL.path
        let resolved = rawURL.resolvingSymlinksInPath().path
        let envTargets: Set<String> = [
            "WINEPREFIX=\(prefixPath)",
            "WINEPREFIX=\(standardized)",
            "WINEPREFIX=\(resolved)"
        ]

        // Darwin proc_listallpids returns PID count (not bytes).
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }

        var capacity = Int(estimatedCount) + 256
        var pids = [pid_t](repeating: 0, count: capacity)
        var actualCount = pids.withUnsafeMutableBytes { rawBuf in
            Int(proc_listallpids(rawBuf.baseAddress, Int32(rawBuf.count)))
        }
        if actualCount >= capacity {
            capacity = actualCount + 512
            pids = [pid_t](repeating: 0, count: capacity)
            actualCount = pids.withUnsafeMutableBytes { rawBuf in
                Int(proc_listallpids(rawBuf.baseAddress, Int32(rawBuf.count)))
            }
        }
        guard actualCount > 0 else { return [] }
        let count = min(actualCount, pids.count)

        var argmax: Int32 = 0
        var argmaxSize = MemoryLayout<Int32>.size
        var mibArgmax: [Int32] = [CTL_KERN, KERN_ARGMAX]
        sysctl(&mibArgmax, 2, &argmax, &argmaxSize, nil, 0)
        if argmax <= 0 { argmax = 65536 }

        var matched: [PrefixProcessInfo] = []
        let selfPid = getpid()
        var procArgsBuffer = [UInt8](repeating: 0, count: Int(argmax))

        for i in 0..<count {
            let pid = pids[i]
            if pid <= 1 || pid == selfPid { continue }

            var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
            var size = procArgsBuffer.count
            let rc = procArgsBuffer.withUnsafeMutableBytes { rawBuf in
                sysctl(&mib, 3, rawBuf.baseAddress, &size, nil, 0)
            }
            guard rc == 0, size > MemoryLayout<Int32>.size else { continue }

            let argc = procArgsBuffer.withUnsafeBytes { rawPtr in
                rawPtr.loadUnaligned(as: Int32.self)
            }
            guard argc >= 0, argc < 4096 else { continue }

            var idx = MemoryLayout<Int32>.size
            while idx < size && procArgsBuffer[idx] != 0 { idx += 1 }
            let execPath = String(decoding: procArgsBuffer[MemoryLayout<Int32>.size..<idx], as: UTF8.self)

            while idx < size && procArgsBuffer[idx] == 0 { idx += 1 }

            var firstArg = ""
            for argIndex in 0..<Int(argc) {
                guard idx < size else { break }
                let start = idx
                while idx < size && procArgsBuffer[idx] != 0 { idx += 1 }
                if argIndex == 0 {
                    firstArg = String(decoding: procArgsBuffer[start..<idx], as: UTF8.self)
                }
                idx += 1
            }

            var hasPrefixEnv = false
            while idx < size {
                while idx < size && procArgsBuffer[idx] == 0 { idx += 1 }
                guard idx < size else { break }
                let start = idx
                while idx < size && procArgsBuffer[idx] != 0 { idx += 1 }
                let envStr = String(decoding: procArgsBuffer[start..<idx], as: UTF8.self)
                if envTargets.contains(envStr) {
                    hasPrefixEnv = true
                    break
                }
                idx += 1
            }

            if hasPrefixEnv {
                matched.append(PrefixProcessInfo(pid: pid, execPath: execPath, firstArg: firstArg))
            }
        }
        return matched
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
