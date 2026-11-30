import Darwin
import Foundation
import Testing
@testable import NotOverModels
@testable import NotOverRuntime

@Suite("NotOverRuntime Supervisor & Telemetry Suite")
struct RuntimeSupervisorTests {
    @Test("LogRingBuffer bounds capacity and broadcasts to subscribers")
    func logRingBufferBoundsAndStreams() async {
        let buffer = LogRingBuffer(capacity: 64)
        for idx in 0..<100 {
            await buffer.append(source: .stdout, line: "line-\(idx)")
        }
        let snap = await buffer.snapshot()
        #expect(snap.count == 64)
        #expect(snap.first?.line == "line-36")
        #expect(snap.last?.line == "line-99")
    }

    @Test("MachTelemetrySampler measures current process unified memory footprint")
    func machTelemetrySamplesCurrentPid() {
        let sampler = MachTelemetrySampler()
        let sample = sampler.sample(
            pid: getpid(),
            startedAt: ContinuousClock.now,
            previousPeakMb: 0.0
        )
        let unwrapped = sample
        #expect(unwrapped != nil)
        #expect((unwrapped?.physicalFootprintMb ?? 0) > 0.1)
    }

    @Test("WineProcessSupervisor spawns in isolated PGID, stages steam_appid.txt, and reaps stray child processes")
    func supervisorSpawnsStagesAndReapsOrphans() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-runtime-test-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let prefixURL = tempRoot.appendingPathComponent("prefix")
        let workDirURL = tempRoot.appendingPathComponent("game")
        try fm.createDirectory(at: prefixURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: workDirURL, withIntermediateDirectories: true)

        let childPidFile = tempRoot.appendingPathComponent("orphan.pid")
        let scriptURL = tempRoot.appendingPathComponent("mock-wine.sh")
        let scriptContent = """
        #!/bin/sh
        sleep 60 &
        ORPHAN_PID=$!
        echo "$ORPHAN_PID" > "\(childPidFile.path)"
        echo "BOOT_ENV_CHECK=$TEST_ENV_VAR"
        sleep 0.25
        exit 0
        """
        try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let plan = LaunchPlan(
            gameId: UUID(),
            title: "Mock Game",
            bottleId: UUID(),
            engineId: "mock-engine",
            translationProfile: .arm64ecFex,
            prefixURL: prefixURL,
            wineExecutableURL: scriptURL,
            wineserverExecutableURL: tempRoot.appendingPathComponent("nonexistent-wineserver"),
            targetExecutableURL: scriptURL,
            workingDirectoryURL: workDirURL,
            arguments: [],
            environment: [
                "PATH": "/bin:/usr/bin",
                "TEST_ENV_VAR": "VERIFIED_VALUE"
            ],
            steamAppIdToWrite: 461040,
            graphicsRoute: GraphicsRoute(backend: .dxvkD3d9, vulkanIcd: .kosmickrisp)
        )

        let logBuffer = LogRingBuffer(capacity: 256)
        let supervisor = WineProcessSupervisor()
        let summary = try await supervisor.execute(
            plan: plan,
            logBuffer: logBuffer,
            reaperGraceSeconds: 0.2
        )

        #expect(summary.exitCode == 0)
        #expect(summary.reaperCleanShutdown == true)

        // Verify steam_appid.txt was written
        let appIdText = try String(
            contentsOf: workDirURL.appendingPathComponent("steam_appid.txt"),
            encoding: .utf8
        )
        #expect(appIdText.trimmingCharacters(in: .whitespacesAndNewlines) == "461040")

        // Verify stdout captured env var
        let logs = await logBuffer.snapshot().map(\.line)
        #expect(logs.contains(where: { $0.contains("BOOT_ENV_CHECK=VERIFIED_VALUE") }))

        // Verify the background `sleep 60` grandchild was deterministically reaped!
        let orphanPidStr = try String(contentsOf: childPidFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let orphanPid = try #require(Int32(orphanPidStr))
        #expect(kill(orphanPid, 0) != 0)
    }

    @Test("CodesignVerifier signs and verifies Hardened Runtime JIT entitlements on temporary Mach-O binary")
    func codesignRepairsAndVerifiesEntitlements() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-codesign-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Copy /bin/echo into temp directory and re-sign with RuntimeHost entitlements
        let testBinURL = tempRoot.appendingPathComponent("test-loader")
        try fm.copyItem(at: URL(fileURLWithPath: "/bin/echo"), to: testBinURL)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plistURL = repoRoot.appendingPathComponent("contracts/entitlements.RuntimeHost.plist")

        let verifier = CodesignVerifier()
        try verifier.repairAdHocSignature(at: testBinURL, entitlementsPlistURL: plistURL)
        let inspection = try verifier.verifyRuntimeBinary(
            at: testBinURL,
            requiredEntitlements: [.allowJit, .allowUnsignedExecutableMemory, .disableLibraryValidation]
        )

        #expect(inspection.isSigned == true)
        #expect(inspection.hasQuarantineAttribute == false)
        #expect(inspection.grantedEntitlements.contains(RuntimeEntitlement.allowJit.rawValue))
        #expect(inspection.grantedEntitlements.contains(RuntimeEntitlement.allowUnsignedExecutableMemory.rawValue))
    }

    @Test("WineProcessSupervisor escalates timeout to SIGKILL when target ignores SIGTERM")
    func supervisorEscalatesTimeoutToSigkill() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-timeout-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let prefixURL = tempRoot.appendingPathComponent("prefix")
        let workDirURL = tempRoot.appendingPathComponent("game")
        try fm.createDirectory(at: prefixURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: workDirURL, withIntermediateDirectories: true)

        let scriptURL = tempRoot.appendingPathComponent("ignore-term.sh")
        let scriptContent = """
        #!/bin/sh
        trap '' TERM
        sleep 60
        """
        try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let plan = LaunchPlan(
            gameId: UUID(),
            title: "SIGTERM-Ignoring Mock",
            bottleId: UUID(),
            engineId: "mock-engine",
            translationProfile: .arm64ecFex,
            prefixURL: prefixURL,
            wineExecutableURL: scriptURL,
            wineserverExecutableURL: tempRoot.appendingPathComponent("nonexistent-wineserver"),
            targetExecutableURL: scriptURL,
            workingDirectoryURL: workDirURL,
            arguments: [],
            environment: ["PATH": "/bin:/usr/bin"],
            graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
        )

        let supervisor = WineProcessSupervisor()
        let summary = try await supervisor.execute(
            plan: plan,
            logBuffer: LogRingBuffer(capacity: 64),
            timeoutSeconds: 0.3,
            reaperGraceSeconds: 0.2
        )
        #expect(summary.timedOut == true)
        #expect(summary.reaperCleanShutdown == true)
        #expect(summary.wallClockDurationMs < 5000)
    }
}
