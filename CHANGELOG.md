# Changelog

All notable changes to **NotOver** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.5.0] - 2026-12-27

### Added
- **PE & Game-Folder Square Icon Discovery (`PEIconExtractor`, `GameIconView`, `EditGameSheet`):**
  - Added `Sources/NotOverPE/PEIconExtractor.swift` to extract `RT_GROUP_ICON` + `RT_ICON` payloads directly from PE32/PE32+ `.rsrc` sections so executables without loose image files resolve desktop artwork cleanly.
  - Upgraded `GameIconCache` to asynchronously scan each game's root folder (climbing past `bin`/`x64` leaf folders safely) for square images (`>= 32px`) via `CGImageSource` headers and added an inline **Found in Game Folder & Executable** picker strip inside `EditGameSheet`.
- **`.app` Shortcut Lifecycle & Directory Normalization (`AppTrampolineExporter`, `AppStore`, `GamesLibraryView`, `GameInspectorView`):**
  - Moved the fallback `.app` shortcut directory from `~/Applications/NotOver Games` to `~/Applications/Games` (keeping `/Applications/Games` primary when writable) and migrated stale `notover.lastAppExportDirectory` preferences.
  - Added `findExportedTrampolines` and `removeExportedTrampolines` plus **Re-export .app Shortcut...**, **Reveal .app Shortcut**, and **Remove .app Shortcut** actions in card menus and the game inspector.
- **Documentation Wiki, CLI Manual & In-App Help Window (`HelpWikiView`, `documentation/CLI_REFERENCE.md`, `documentation/wiki/`):**
  - Added comprehensive CLI manual (`documentation/CLI_REFERENCE.md`) and five wiki guides (`documentation/wiki/Home.md`, `GUI-Guide.md`, `CLI-Guide.md`, `Bottles-Engines-and-Graphics.md`, `Troubleshooting-and-FAQ.md`) with links from `README.md` and `documentation/04_USER_GUIDE.md`.
  - Added native `HelpWikiView` accessible via **Help -> NotOver Help & Wiki** (`Cmd+?`) and **Help -> CLI Command Reference**.
- **Regular & Advanced Mode UI Refinement (`NotOverApp`, `GamesLibraryView`, `GameInspectorView`, `InfrastructureView`, `EngineCatalogView`, `DiagnosticsView`, `LiveConsoleDrawer`):**
  - Moved search and filter chips (**All**, **Playing**, **Verified**, `Cmd+F`) into a fixed `.safeAreaInset` library header and moved `StatusBannerStrip` to a bottom overlay so window tab bars and toolbar controls never shift horizontally or vertically across tabs.
  - Refined Regular Mode cards (`152pt` atmospheric artwork, consumer status labels), welcoming 3-tile `EmptyLibraryStateView`, `196pt` hero `GameInspectorView`, and Advanced Mode telemetry pills, topology badges, KPI tiles, and filterable terminal badges (`SUP`/`OUT`/`ERR`).
- **Sparkle 2 Auto-Updates & Apple Notarization Pipeline (`Package.swift`, `NotOverApp`, `scripts/`):**
  - Added Sparkle 2 (`2.11.1`, `https://github.com/sparkle-project/Sparkle`) via SwiftPM and `UpdateController` (`@MainActor @Observable` wrapper around `SPUStandardUpdaterController` safely disabled when running outside `.app` bundles).
  - Exposed **Check for Updates...** in the macOS application menu (`CommandGroup(after: .appInfo)`) and a **Software Updates** section inside `NotOverSettingsView` (`Cmd+,`).
  - Added `scripts/sign-notover-app.sh` to sign `Sparkle.framework` helpers (`Downloader.xpc`, `Installer.xpc`, `Updater.app`, `Autoupdate` preserving its identifier entitlement) inside-out before signing `notover` and `NotOver.app` with Hardened Runtime, wired `SUFeedURL` + `SUPublicEDKey` into `scripts/bundle-app.sh`, and added `xcrun notarytool` + `xcrun stapler` + EdDSA `appcast.xml` generation (`sign_update`) to `scripts/package-dist.sh`.

### Fixed
- **Card `onHover` Y-Axis Hit-Test Bounds (`GameIconView`, `GamesLibraryView`):**
  - Bounded `GameArtworkBanner`'s blurred `.scaledToFill().scaleEffect(1.32)` artwork inside `GeometryReader` with `.compositingGroup()` and `.allowsHitTesting(false)`, and switched `GameGridCard` to local `isHovered` state with explicit `.contentShape(...)` before `.onHover` so portrait Steam artwork never steals hover events from rows above.
- **Games Library Card Layout & Console Picker Overlap (`GamesLibraryView`, `LiveConsoleDrawer`, `DiagnosticsView`):**
  - Moved the **Play / Stop** button cleanly into the card metadata footer so it no longer overlaps centered game artwork on narrow library cards, added an explicit **Stopping** badge, removed the segmented source picker's `maxWidth: 260` clip so **Stderr** is never truncated by **Filter logs...**, and added `stoppingGameIds` progress state to `DiagnosticsView`.
- **Wine `winhttp` Async `WinHttpCloseHandle` Use-After-Free Crash Across `arm64ec-fex` & `osx64` (`engine-recipes/`, `EngineCatalogDownloader`, `wine-11.23-arm64ec-fex-r1`, `wine-11.21-osx64-r1`):**
  - Root-caused both identical `GenshinImpact.exe` `[CRIWARE] Vip` mid-mission crashes (`ucrtbase!memcpy` write access violation at `0x2000` bytes inside `winhttp!WinHttpReadData` -> `task_read_data` -> `task_callback`): `request_vtbl.handle_closing` was `NULL`, `queue_task`/`cancel_queue` did not prevent queued or in-flight `task_read_data` from writing into caller-freed buffers after `WinHttpCloseHandle`, and `netconn_cancel_io` lacked a `-1` socket guard.
  - Added `engine-recipes/patches/wine/0001-winhttp-Cancel-and-guard-request-queue-on-handle-close.patch`, wired it into `engine-recipes/build-wine-arm64ec.sh` and `engine-recipes/build-winhttp-osx64.sh` (`assemble-engine-bundle.sh`), deduplicated `GStreamer.framework` `libMoltenVK.dylib` in `--arch osx64`, and updated `EngineCatalogDownloader.stageEngineRuntimeDLLs` to sync `winhttp.dll` across engine switches.
  - Added synthetic regression probe `engine-recipes/probes/winhttp_cancel_smoke.c` (`20x` async `WinHttpReadData` + `WinHttpCloseHandle` + immediate `VirtualFree` race cycles) to `build-probes.sh` and `run-rung0-smoke.sh` (verified on both `wine-11.23-arm64ec-fex-r1` in `1073 ms` and `wine-11.21-osx64-r1` in `1193 ms`).
- **ARM64EC Backward Conditional Branch Cooperative Suspend Check & Engine Switch DLL Cleanup (`engine-recipes/`, `EngineCatalogDownloader`, `wine-11.23-arm64ec-fex-r1`):**
  - Added `engine-recipes/patches/fex/0002-ARM64EC-Emit-suspend-check-on-backward-CondJump.patch` in `FEXCore::CPU::Arm64JITCore::Op_CondJump` (`BranchOps.cpp`) so backward conditional branches (`TrueTargetLabel->Backward.Location`) call `EmitSuspendInterruptCheck()`, preventing three-way `SuspendDoorbell` / `NtGetContextThread` deadlocks in tight x86_64 spin loops (such as `GenshinImpact.exe` after `FirstChangeToHomeCallback`).
  - Added synthetic regression probe `engine-recipes/probes/suspend_spinloop_smoke.c` to `build-probes.sh` and `run-rung0-smoke.sh` (`10x` `SuspendThread` + `GetThreadContext` over a syscall-free tight backward loop).
  - Updated `EngineCatalogDownloader.stageEngineRuntimeDLLs` (`syncBuiltinOrClear`) to clear stale FEX `xtajit64.dll` / `xtajit.dll` / `libarm64ecfex.dll` / `libwow64fex.dll` binaries when switching a bottle back to `x86_64-rosetta-diagnostic`.
- **Unified `wine.app` Entitlement Loader & Bottle Maintenance Serialization (`EngineManifest`, `RegistrySynthesizer`, `AppStore`):**
  - Added `ResolvedEnginePaths.preferredWineLoaderURL` and `baseRuntimeEnvironment(prefixURL:syncPrimitive:wineDebug:)` so `RegistrySynthesizer.synthesizeApplyLaunchPlan`, `DependencyVerbInstaller`, `GameInstallerService`, `SelfTestHarnessRunner`, `EnvironmentSynthesizer`, `NotOverCLI`, and `AppStore` all launch `wine.app/Contents/MacOS/wine` (`custom-x18-abi-toggle`) instead of `wine/bin/wine` (fixing `regedit` / `wineboot` hangs in `wine-11.23-arm64ec-fex-r1`).
  - Serialized per-bottle maintenance tasks (`saveAndApplyBottleConfig`, `installVerb`) against `AppStore.launchGame` so clicking **Play** right after **Save & Apply Registry** waits cleanly instead of racing `wineserver`.
- **ARM64EC `highmem` Low `KUSER_SHARED_DATA` Redirection (`engine-recipes/`, `wine-11.23-arm64ec-fex-r1`):**
  - Added `engine-recipes/patches/fex/0001-ARM64EC-Redirect-highmem-KUSER_SHARED_DATA-reads.patch` in `Source/Windows/ARM64EC/Module.cpp` (`HandleLowSharedUserDataRead`) and applied it in `engine-recipes/build-fex-arm64ec.sh` so FEX's ARM64EC dispatcher transparently redirects read faults in `[0x7FFE0000, 0x7FFE1000)` to `highmem` `KUSER_SHARED_DATA` at `0x1007FFE0000` (when `0x7FFE0000` is unmapped) before guest exception handlers run.
  - Added synthetic regression probe `engine-recipes/probes/kuser_shared_data_smoke.c` to `build-probes.sh` and `run-rung0-smoke.sh`, and verified `GenshinImpact.exe` boots on `wine-11.23-arm64ec-fex-r1` (`DXMT` `D3D_FEATURE_LEVEL_11_1`, `Home LoadScene` / `FirstChangeToHomeCallback`) without Rosetta 2 or disabling SIP.
- **`wine.app` Entitlement Loader & Bottle Engine Switch Staging (`EnvironmentSynthesizer`, `EngineCatalogDownloader`):**
  - Updated `EnvironmentSynthesizer.synthesizeLaunchPlan` to launch `unixLibDir/wine.app/Contents/MacOS/wine` (carrying `com.apple.security.custom-x18-abi-toggle`) as `LaunchPlan.wineExecutableURL` when present.
  - Updated `EngineCatalogDownloader.switchBottleEngine` to pre-stage `xtajit64.dll`, `xtajit.dll`, `libarm64ecfex.dll`, `libwow64fex.dll`, and DXMT `winemetal.dll` into existing bottles and clear stale `winegstreamer.dll` leftovers.
- **macOS 26.0 Engine Bundle ABI Compatibility (`engine-recipes/`, `wine-11.23-arm64ec-fex-r1`):**
  - Pinned `MACOSX_DEPLOYMENT_TARGET=26.0` (`MacOSX26.5.sdk`), `ac_cv_func_pipe2=no`, `vtool` Homebrew dylib `LC_BUILD_VERSION` normalization, and an assembly compatibility gate across `build-wine-arm64ec.sh`, `build-fex-arm64ec.sh`, `build-kosmickrisp.sh`, and `assemble-engine-bundle.sh` so `ntdll.so` and all engine Mach-Os run on macOS 26.0+ without linking macOS 27-only `_pipe2`.
- **macOS `.app` Shortcut Export (`AppTrampolineExporter`, `NotOverApp`):**
  - Defaulted `.app` shortcut destination to `/Applications/Games` when writable (falling back to `~/Applications/NotOver Games`) and added an `NSSavePanel` destination picker when choosing **Export .app Shortcut...**.
  - Embedded `Contents/Resources/AppIcon.icns` (`CFBundleIconFile`) from the game's resolved icon (`sips` + `iconutil`, falling back to `NotOver`'s icon), detached `notover run` via `nohup` with missing-CLI alert guard, normalized `CFBundleIdentifier`, and refreshed LaunchServices (`lsregister -f`).
  - Displayed export completion banner with **Reveal in Finder** in both Standard and Advanced Mode.

### Added
- **Multi-Setup Installer Sequences & `.notover` Packaging (`0.3.0-m1 (4)`, `#21`):**
  - Added backward-compatible `installerSteps` to `contracts/notover-recipe.schema.json` and `NotOverRecipe` (`RecipeInstallerStep`) to represent ordered multi-step setup workflows (e.g. Base Game -> Expansion/DLC -> Patch).
  - Added `GameInstallerService.orderInstallerSequence(_:)` and `discoverSiblingInstallers(for:)` to deterministically order base, DLC/expansion, and patch installers and auto-detect companion setups, plus `NotOverRecipeService.installerCompanionFiles(forMany:)` and APFS `clonefile(2)` + store-level `--zlibCompressionLevel 0` staging for multi-GB `.exe`/`.bin` payloads.
  - Enabled multi-setup selection, queue reordering, auto-sequencing, and sequential `Wine` or `innoextract` execution in `RunInstallerSheet`, `ExportRecipeSheet`, `ImportRecipeSheet`, and `notover install` / `notover export-recipe`.
- **Pure ARM64EC Wine + FEX + DXMT Engine Bundle (`PR #17`, `#1`–`#3`, `#4`):**
  - Added `engine-recipes/build-wine-arm64ec.sh`, `engine-recipes/build-fex-arm64ec.sh`, `engine-recipes/build-dxmt-arm64ec.sh`, and `engine-recipes/patches/wine-11.23-highmem-no-4k.patch`.
  - Extended `engine-recipes/assemble-engine-bundle.sh` with `--arch arm64ec|osx64` to produce schema-validated `wine-11.23-arm64ec-fex-r1` (`arm64` Wine `11.23` + `FEX-darwin` `xtajit64.dll` + native `arm64` `DXMT v0.81` `winemetal.so` + `KosmicKrisp` Vulkan 1.4).
  - Added `engine-recipes/probes/wow64_seh_smoke32.c` (`#4`) documenting the stock macOS 27 SIP/AMFI `com.apple.developer.cross-architecture-support` boundary for 32-bit `i386` WoW64.
- **Minimal Self-Test Probe Harness (`PR #18`, `#14`):**
  - Added `engine-recipes/probes/notover_test.c` (`14848` bytes PE32+ testing Win32 GUI windowing, `DXMT` D3D11 rendering on `Apple M5`, `Z:\` quarantine, and Steam env flags).
  - Added `SelfTestHarnessRunner` (`notover doctor --self-test`), bundled `Resources/Probes/notover_test.exe` in `scripts/bundle-app.sh`, and exposed **Run test.exe Self-Test** inside `DiagnosticsView`.
- **Standard vs. Advanced HIG Interface (`PR #19`, `#15`):**
  - Simplified `NotOver.app` **Standard Mode** (`notover.advancedMode = false` default) to show only the Games grid, core management actions, single card Play/Stop status, and native **Settings** (`Cmd+,`).
  - Moved technical infrastructure, PE inspection telemetry, DXMT/MetalFX controls, Engine/Sync pickers, console logs, and `test.exe` diagnostics behind **Advanced Mode** in `NotOverSettingsView`.
- **Agentic Engineering Standard Documentation Suite (`#16`):**
  - Replaced legacy `PRD.md` / `TECH_DOCS.md` with numbered SW-STE100 specs (`documentation/01_SRS.md` through `documentation/08_DECISION_LOG.md`), updated Requirements Traceability Matrix (`06_VV.md`), and SQA audit ledger (`07_SQA.md`).

## [0.2.0] - 2026-11-30

### Added
- **Cycle 2 Core & CLI Capabilities:**
  - `RegistrySynthesizer` (`notover bottle config --apply`) for `winemac.drv` Retina Mode, `LogPixels` DPI (`96`–`384`), Windows version, and virtual desktop configuration (`ADR-007`).
  - `DependencyVerbInstaller` (`notover verb list/install`) with SHA-256 local caching under `~/Library/Caches/NotOver/Verbs/`.
  - `ShaderVaultManager` inspection & purge (`notover vault status/purge`).
  - `AppTrampolineExporter` (`notover export-app`) generating standalone `.app` Spotlight/Dock shortcuts under `~/Applications/NotOver Games/`.
- **SwiftUI Controls:** Added `BottleSettingsSheet` (Retina/DPI, sync primitive, virtual desktop, dependency verbs, ShaderVault purge), `MetalFX` spatial scale slider, and `Export .app` toolbar action in `NotOverApp`.
- **Expanded M5 Hardware Smoke Suite (6/6 Passing):** Added `d3d9_smoke32.exe` (`i686` 32-bit `WoW64` DXVK -> KosmicKrisp) and `opengl_smoke.exe` (`x86_64` OpenGL WGL), plus diagnostic `d3d12_smoke.c` (`vkd3d-proton` probe documenting `KosmicKrisp` `VK_EXT_transform_feedback` requirement for Cycle 4).

## [0.1.0] - 2026-11-30

### Added
- **Zero-VM FOSS Engine Bundle (`wine-11.21-osx64-r1`):** Reproducible build recipes (`engine-recipes/`) assembling Wine 11.21, custom-patched `winemac.so` (`_macdrv_functions` export + `RTLD_GLOBAL` constructor + `contentView` fallback for 1-hop `3Shain/dxmt` v0.80), universal Mesa `KosmicKrisp` Vulkan 1.4 driver, `DXVK` v3.2, `vkd3d-proton` v3.1, and `FEX-darwin` v0.1.1, signed with Hardened Runtime JIT entitlements.
- **Swift 6 Modular Orchestrator & UI:** Zero-dependency `Package.swift` across `NotOverModels`, `NotOverPE` (static PE32/PE32+/ARM64EC + Unity IL2CPP/Mono D3D11 auto-routing), `NotOverCore` (APFS `clonefile(2)` bottles, `Z:\` quarantine, `G:\` DOS path translation, `ShaderVaultManager`), `NotOverRuntime` (`posix_spawn` PGID supervisor, `proc_pid_rusage` Mach RSS telemetry, `KERN_PROCARGS2` prefix orphan reaper), `NotOverBridges` (Steam VDF + `DepotDownloader` QR flow), `notover` CLI, and native SwiftUI `NotOver.app` (`3.87 MB`).
- **Rung 0 & Rung 1 Hardware Verification (Apple M5 / macOS 27.0.1):**
  - Rung 0 (4/4 synthetic probes): `pe_exit64.exe`, `pe_exit32.exe` (WoW64), `d3d9_smoke.exe` (DXVK + KosmicKrisp), and `d3d11_smoke.exe` (1-Hop DXMT -> Metal 4) all pass with zero lingering processes.
  - Rung 1 MMMVP (**`Papers, Please`**, Steam AppID `239030`, x86_64 Unity IL2CPP): auto-routed to `dxmt_d3d11`, resolves `G:\PapersPlease_Data` without `Z:\` root exposure, initializes Direct3D 11.0 (`level 11.1`, Renderer `Apple M5`), and exits cleanly (`466.4 MB` peak RSS, `0` orphan processes).
- **Governance & Contracts:** MIT license boundary, JSON Schema (2020-12) contracts (`contracts/*.schema.json`), Mach-O JIT entitlements, CI workflow, and 4-tier architecture specification suite.
