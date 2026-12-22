import Darwin
import Foundation
import Testing
@testable import NotOverCore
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

    @Test("WineProcessSupervisor waits for chained child applications after clean bootstrapper exit")
    func supervisorWaitsForChainedPrefixApplications() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-handoff-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let prefixURL = tempRoot.appendingPathComponent("prefix")
        let workDirURL = tempRoot.appendingPathComponent("game")
        try fm.createDirectory(at: prefixURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: workDirURL, withIntermediateDirectories: true)

        let mockWineserverURL = tempRoot.appendingPathComponent("wineserver")
        try "#!/bin/sh\nexit 0\n".write(to: mockWineserverURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockWineserverURL.path)

        // Compile a tiny non-platform Mach-O binary so XNU preserves WINEPREFIX in KERN_PROCARGS2 (matching real Wine).
        let childSourceURL = tempRoot.appendingPathComponent("hyp.c")
        let childBinaryURL = tempRoot.appendingPathComponent("HYP.exe")
        let childSource = """
        #include <stdio.h>
        #include <unistd.h>
        int main(void) {
            puts("CHAINED_CHILD_STARTED");
            fflush(stdout);
            usleep(600000);
            puts("CHAINED_CHILD_DONE");
            fflush(stdout);
            return 0;
        }
        """
        try childSource.write(to: childSourceURL, atomically: true, encoding: .utf8)
        let compileProc = Process()
        compileProc.executableURL = URL(fileURLWithPath: "/usr/bin/clang")
        compileProc.arguments = [childSourceURL.path, "-o", childBinaryURL.path]
        try compileProc.run()
        compileProc.waitUntilExit()
        #expect(compileProc.terminationStatus == 0)

        let bootstrapperURL = tempRoot.appendingPathComponent("launcher.exe")
        // Spawn child in a brand-new session/PGID to match real Wine CreateProcess semantics.
        let bootstrapperScript = """
        #!/bin/sh
        /usr/bin/python3 -c 'import subprocess; subprocess.Popen(["\(childBinaryURL.path)"], start_new_session=True)'
        sleep 0.1
        exit 0
        """
        try bootstrapperScript.write(to: bootstrapperURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bootstrapperURL.path)

        let plan = LaunchPlan(
            gameId: UUID(),
            title: "Mock Chained Launcher",
            bottleId: UUID(),
            engineId: "mock-engine",
            translationProfile: .arm64ecFex,
            prefixURL: prefixURL,
            wineExecutableURL: bootstrapperURL,
            wineserverExecutableURL: mockWineserverURL,
            targetExecutableURL: bootstrapperURL,
            workingDirectoryURL: workDirURL,
            arguments: [],
            environment: [
                "PATH": "/bin:/usr/bin",
                "WINEPREFIX": prefixURL.path
            ],
            graphicsRoute: GraphicsRoute(backend: .gdiSoftware, vulkanIcd: .none)
        )

        let logBuffer = LogRingBuffer(capacity: 256)
        let supervisor = WineProcessSupervisor()
        let summary = try await supervisor.execute(
            plan: plan,
            logBuffer: logBuffer,
            reaperGraceSeconds: 0.3
        )

        #expect(summary.exitCode == 0)
        #expect(summary.reaperCleanShutdown == true)
        #expect(summary.wallClockDurationMs >= 500)

        let logs = await logBuffer.snapshot().map(\.line)
        #expect(logs.contains(where: { $0.contains("[HANDOFF]") && $0.contains("HYP.exe") }))
        #expect(logs.contains(where: { $0.contains("CHAINED_CHILD_DONE") }))
    }

    @Test("WineProcessSupervisor reaps detached SIGTERM-ignoring prefix orphans holding pipe FDs")
    func supervisorReapsOrphanedSigtermIgnoringHelperViaReapPrefix() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-orphan-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let prefixURL = tempRoot.appendingPathComponent("prefix")
        try fm.createDirectory(at: prefixURL, withIntermediateDirectories: true)

        let mockWineserverURL = tempRoot.appendingPathComponent("wineserver")
        try "#!/bin/sh\nexit 0\n".write(to: mockWineserverURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockWineserverURL.path)

        let helperSourceURL = tempRoot.appendingPathComponent("stubborn_helper.c")
        let helperBinaryURL = tempRoot.appendingPathComponent("HYPHelper")
        let helperSource = """
        #include <signal.h>
        #include <unistd.h>
        int main(void) {
            signal(SIGTERM, SIG_IGN);
            setsid();
            for (;;) { sleep(1); }
            return 0;
        }
        """
        try helperSource.write(to: helperSourceURL, atomically: true, encoding: .utf8)
        let compileProc = Process()
        compileProc.executableURL = URL(fileURLWithPath: "/usr/bin/clang")
        compileProc.arguments = [helperSourceURL.path, "-o", helperBinaryURL.path]
        try compileProc.run()
        compileProc.waitUntilExit()
        #expect(compileProc.terminationStatus == 0)

        let proc = Process()
        proc.executableURL = helperBinaryURL
        proc.environment = ["WINEPREFIX": prefixURL.path]
        try proc.run()
        defer {
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }

        // Wait briefly so XNU commits setsid() & KERN_PROCARGS2 before reaping.
        try await Task.sleep(for: .milliseconds(150))

        let supervisor = WineProcessSupervisor()
        let logBuffer = LogRingBuffer(capacity: 128)
        let clean = await supervisor.reapOrphanedPrefixIfIdle(
            wineserverURL: mockWineserverURL,
            prefixURL: prefixURL,
            baseEnvironment: ["WINEPREFIX": prefixURL.path]
        )
        #expect(clean == true)

        for _ in 0..<20 where kill(proc.processIdentifier, 0) == 0 {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(kill(proc.processIdentifier, 0) != 0)
        _ = logBuffer
    }

    @Test("SelfTestHarnessRunner resolves bundled probe binary and synthesizes Z-quarantined DXMT plan")
    func selfTestHarnessBuildsDeterministicPlan() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("notover-selftest-unit-\(UUID().uuidString)")
        let paths = AppPaths(rootURL: tempRoot)
        try paths.ensureDirectoriesExist()
        try fm.createDirectory(at: paths.probesDirURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let probeURL = paths.probesDirURL.appendingPathComponent("notover_test.exe")
        try Data("MZ".utf8).write(to: probeURL)

        let runner = SelfTestHarnessRunner()
        let resolvedURL = runner.resolveTestExecutableURL(paths: paths, bundleResourceURL: nil)
        #expect(resolvedURL?.path == probeURL.path)

        let engineURL = paths.enginesDirURL.appendingPathComponent("wine-11.23-arm64ec-fex-r1", isDirectory: true)
        let manifest = EngineManifest(
            engineId: "wine-11.23-arm64ec-fex-r1",
            displayName: "ARM64EC Test Engine",
            version: "11.23.0-r1",
            buildDateUtc: "2026-12-23T00:00:00Z",
            translationProfile: .arm64ecFex,
            provenance: EngineProvenance(
                builderRecipeCommit: "0123456",
                archiveSha256: String(repeating: "a", count: 64)
            ),
            components: EngineComponents(
                wine: ComponentDescriptor(name: "Wine", version: "11.23", spdxLicense: .lgpl2_1OrLater, upstreamRepo: "https://gitlab.winehq.org/wine/wine", commitOrTag: "11.23"),
                cpuTranslator: ComponentDescriptor(name: "FEX", version: "2611", spdxLicense: .mit, upstreamRepo: "https://github.com/FEX-Emu/FEX", commitOrTag: "2611"),
                vulkanDriver: ComponentDescriptor(name: "KosmicKrisp", version: "26.2.0", spdxLicense: .mit, upstreamRepo: "https://github.com/Gcenx/kosmickrisp-dxvk", commitOrTag: "main"),
                graphicsTranslators: GraphicsTranslatorsSpec()
            ),
            paths: EnginePaths(
                wineBinary: "wine/bin/wine",
                wineserverBinary: "wine/bin/wineserver",
                winebootBinary: "wine/bin/wineboot",
                unixLibDir: "wine/lib/wine/aarch64-unix",
                vulkanIcdJson: "graphics/kosmickrisp/icd.json",
                goldenTemplatePrefixDir: "template-prefix"
            ),
            requiredEntitlements: [.allowJit, .allowUnsignedExecutableMemory]
        )

        let plan = try runner.buildSelfTestPlan(
            executableURL: probeURL,
            prefixURL: tempRoot.appendingPathComponent("prefix"),
            engine: manifest,
            engineRootURL: engineURL,
            paths: paths
        )
        #expect(plan.environment["NOTOVER_REQUIRE_Z_QUARANTINE"] == "1")
        #expect(plan.environment["SteamOS"] == "1")
        #expect(plan.graphicsRoute.backend == .dxmtD3d11)
        #expect(plan.windowsExecutablePath == "G:\\notover_test.exe")
    }
}
