# NotOver Master SDLC Task Backlog (`Cycle 0` – `Cycle 5`)

All engineering work in **NotOver** is decomposed into atomic, dependency-linked tasks mapped to the **6-Stage SDLC Protocol** defined in [documentation/GIT_AND_SDLC.md](./documentation/GIT_AND_SDLC.md).

- **Status Legend:** `[DONE]` Completed | `[READY]` Unblocked & ready to start | `[PENDING]` Waiting on upstream dependency

---

## Foundation — Architecture, Contracts & Governance (`Pre-Cycle 0`)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-001` | Stage 1 | `repo` | `[DONE]` | Initialize Git `main` trunk, `.gitignore` (`temp/` excluded), `.gitattributes`, `.editorconfig`, MIT `LICENSE`, and `.agent/rules/repository-invariants.md`. | — |
| `TASK-002` | Stage 2 | `schema` | `[DONE]` | Author JSON Schema (2020-12) contracts (`engine-manifest`, `bottle-config`, `game-profile`) and Mach-O JIT entitlements (`entitlements.RuntimeHost.plist`). | `TASK-001` |
| `TASK-003` | Stage 1 | `docs` | `[DONE]` | Author `PRD.md`, `TECH_DOCS.md` (with ADRs `001`–`006`), `ENGINE_BUILD_SPEC.md`, `GIT_AND_SDLC.md`, SVG diagrams (`docs/resources/`), `ARCHITECTURE.md`, and `README.md`. | `TASK-002` |
| `TASK-004` | Stage 6 | `ci` | `[DONE]` | Configure `.github/workflows/ci.yml` (Gate 1–4 pipeline), PR contract template, and structured bug/compatibility issue forms. | `TASK-002` |

---

## Cycle 0 (`v0.0.1`) — FOSS Toolchain & Engine Proof-of-Life (`Rung 0`)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-010` | Stage 2 | `ci` | `[DONE]` | Create `scripts/verify.sh` local verification runner enforcing JSON Schema validation, `plutil -lint`, zero-emoji scan, and Swift build/test hooks. | `TASK-004` |
| `TASK-011` | Stage 3 | `recipe` | `[DONE]` | Write `engine-recipes/bootstrap-toolchains.sh` to audit/install Homebrew build deps (`meson`, `cmake`, `ninja`, `llvm`, `spirv-tools`) and pinned `llvm-mingw` (`arm64ec` + `i686` + `x86_64`). | `TASK-003` |
| `TASK-012` | Stage 2 | `recipe` | `[DONE]` | Author & compile tiny open-source C synthetic probes (`pe_exit64.exe`, `pe_exit32.exe`, `d3d9_smoke.exe`, `d3d11_smoke.exe`) via `llvm-mingw` for copyright-free CI/CLI smoke tests. | `TASK-011` |
| `TASK-013` | Stage 3 | `recipe` | `[DONE]` | Write `engine-recipes/build-kosmickrisp.sh` to compile Mesa `kosmickrisp` (`libvulkan_kosmickrisp.dylib` + relative ICD JSON) against macOS 27 Metal 4 SDK. | `TASK-011` |
| `TASK-014` | Stage 3 | `recipe` | `[DONE]` | Write `engine-recipes/assemble-engine-bundle.sh` integrating `Wine 11 ARM64EC` (`-Wl,-pagezero_size,0x4000`), `FEX-darwin` (`xtajit64.dll` / `xtajit.dll`), `KosmicKrisp`, `DXVK (arm64ec)`, and `DXMT (arm64ec)`. | `TASK-013` |
| `TASK-015` | Stage 3 | `recipe` | `[DONE]` | Implement Hardened Runtime `codesign` pass (`entitlements.RuntimeHost.plist`), Golden Template Prefix generation (`Z:\` stripped), SHA-256 sealing, and `manifest.json` emission. | `TASK-014` |
| `TASK-016` | Stage 4 | `recipe` | `[DONE]` | **[GATE: Rung 0]** Execute `pe_exit64.exe` (1733ms), `pe_exit32.exe` (527ms), `d3d9_smoke.exe` (DXVK+KosmicKrisp, 5835ms), and `d3d11_smoke.exe` (1-Hop DXMT Metal 4 via Wine 11.21 `winemac.so` bridge, 14069ms) on Apple M5; all 4/4 pass with exit `0` and `0` stray `wineserver` processes. | `TASK-012`, `TASK-015` |

---

## Cycle 1 (`v0.1.0`) — MMMVP: `Papers, Please` (`Rung 1`)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-101` | Stage 2 | `models` | `[DONE]` | Scaffold `Package.swift` (`swift-tools-version: 6.2`, Swift 6 strict concurrency) and implement `NotOverModels` DTOs with 100% JSON Schema round-trip unit tests. | `TASK-002` |
| `TASK-102` | Stage 2 | `pe` | `[DONE]` | Implement `NotOverPE` (`PEBinaryInspector`): DOS/COFF/OptionalHeader parser, RVA-to-section mapper, `.idata` & delay-load DLL extractor, Unity IL2CPP/Mono D3D11+DXGI auto-detection, and runtime tag detector + unit/fuzz tests. | `TASK-101` |
| `TASK-103` | Stage 3 | `core` | `[DONE]` | Implement `EngineRegistryActor` in `NotOverCore`: discover installed Engine Bundles, verify SHA-256 & required Mach-O JIT entitlements, and expose active engines. | `TASK-101` |
| `TASK-104` | Stage 3 | `core` | `[DONE]` | Implement `BottleCloneService` using Darwin `clonefile(2)` (`< 50 ms`, `~0 MB` initial APFS delta), scoped `dosdevices/` drive links (`Z:\` omitted, `G:\` mapped to game dir), and path-containment checks + unit tests. | `TASK-103` |
| `TASK-105` | Stage 3 | `core` | `[DONE]` | Implement `GraphicsRouter` & `EnvironmentSynthesizer` pure functions (`PEMetadata` -> `DXMT`/`DXVK+KosmicKrisp`/`vkd3d-proton`, `G:\` DOS path translation, `WINEMSYNC=1`, `steam_appid.txt` writer) with unit coverage. | `TASK-102`, `TASK-104` |
| `TASK-106` | Stage 3 | `runtime` | `[DONE]` | Implement `WineProcessSupervisor` actor (`posix_spawn` with `POSIX_SPAWN_SETPGROUP`, sanitized env, bounded `LogRingBuffer`, `proc_pid_rusage` RSS sampler, `wineserver -k` + `KERN_PROCARGS2` prefix reaper) + lifecycle tests. | `TASK-105` |
| `TASK-107` | Stage 3 | `cli` | `[DONE]` | Build `notover` CLI (`doctor`, `inspect`, `engine list`, `bottle create`, `game add`, `run`, `steam`) wired to `NotOverCore` and `NotOverRuntime`. | `TASK-106` |
| `TASK-108` | Stage 4 | `runtime` | `[DONE]` | **[GATE: Rung 1 CLI]** Validate **`Papers, Please`** (`PapersPlease.exe`, AppID `239030`, x86_64 Unity IL2CPP; replaces retired Pico Park Classic, while D3D9 via DXVK+KosmicKrisp was also verified). Inspected -> auto-routed to `dxmt_d3d11`, `G:\PapersPlease_Data` resolved, Direct3D 11.0 [level 11.1] initialized on Apple M5, `peakFootprint=466.4MB`, `cleanReap=true`, `status=verified_gold`. | `TASK-016`, `TASK-107` |
| `TASK-109` | Stage 5 | `ui` | `[DONE]` | Implement `NotOverApp` SwiftUI macOS 27 MV shell (`AppStore` `@MainActor @Observable`, `SidebarLibraryView`, `AddLocalExecutableSheet` with instant PE preview, `GameInspectorView`, Metal HUD switch, `LiveConsoleDrawer`). | `TASK-108` |
| `TASK-110` | Stage 6 | `repo` | `[DONE]` | Add `scripts/bundle-app.sh` (3.8 MB signed `.app` bundle, within <15 MB budget), pass all 4 verification gates (24/24 tests), update `CHANGELOG.md`, and tag `v0.1.0`. | `TASK-010`, `TASK-109` |

---

## Cycle 2 (`v0.2.0`) — 32-Bit `WoW64`, OpenGL `Zink`, & Retina Polish (`Rung 2`)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-201` | Stage 1 | `docs` | `[DONE]` | Record ADR (`ADR-007`) & test specification for 32-bit `i386` `WoW64` low-4GB reservation, OpenGL -> Metal, and Retina DPI registry synthesis. | `TASK-110` |
| `TASK-202` | Stage 3 | `recipe` | `[DONE]` | Add & verify `d3d9_smoke32.exe` (`i686` 32-bit `WoW64` DXVK -> KosmicKrisp) and `opengl_smoke.exe` (`x86_64` OpenGL WGL) in `engine-recipes/build-probes.sh` + `run-rung0-smoke.sh`. | `TASK-201` |
| `TASK-203` | Stage 3 | `core` | `[DONE]` | Implement `RegistrySynthesizer` for `winemac.drv` Retina Mode, custom DPI (`96`–`384`), and optional virtual desktop bounds (`notover bottle config --apply`). | `TASK-201` |
| `TASK-204` | Stage 3 | `core` | `[DONE]` | Implement native `DependencyVerbInstaller` (`vcrun2022_x64`, `vcrun2022_x86`, `vcrun2013_x64`) with SHA-256 local download caching (`~/Library/Caches/NotOver/Verbs`) and `notover verb list/install`. | `TASK-203` |
| `TASK-205` | Stage 4 | `runtime` | `[PARTIAL]` | **[GATE: Rung 2]** `Papers, Please` (`x86_64` Unity IL2CPP), `d3d9_smoke32.exe` (`i386` WoW64 D3D9), and `opengl_smoke.exe` verified on M5; `shapez.io` Windows depot pending user Steam QR fetch. | `TASK-202`, `TASK-204` |
| `TASK-206` | Stage 5 | `ui` | `[DONE]` | Add `BottleSettingsSheet` (DPI slider, Retina toggle, Windows/Sync pickers, Dependency Verb installer, ShaderVault purge) + `Export .app` button to `NotOverApp` and release `v0.2.0`. | `TASK-205` |

---

## Cycle 3 (`v0.3.0`) — 1-Hop `DXMT` DirectX 11, Shader Vault & Unity (`Rung 3`)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-301` | Stage 2 | `core` | `[DONE]` | Implement `ShaderVaultManager` binding content-addressed `DXMT`, `KosmicKrisp`, `DXVK`, and `vkd3d-proton` cache directories + `totalSizeBytes()` / `purgeAll()` + `notover vault status/purge`. | `TASK-206` |
| `TASK-302` | Stage 3 | `core` | `[DONE]` | Wire full **1-Hop `DXMT` (`dxmt_d3d11`)** routing + `MetalFX` spatial scale controls (`DXMT_METALFX_SPATIAL_SCALE`) and multi-DLL companion scanner (`UnityPlayer.dll` / `GameAssembly.dll`) in `NotOverPE` & `GraphicsRouter`. | `TASK-301` |
| `TASK-303` | Stage 3 | `recipe` | `[DONE]` | Enable GStreamer `mfplat` media foundation codecs in Engine Bundle `r3` and stress-test `FEX-darwin` APC/signal masks under multithreaded Unity Boehm GC & `IL2CPP`. | `TASK-302` |
| `TASK-304` | Stage 4 | `runtime` | `[IN_PROGRESS]` | **[GATE: Rung 3]** **`Overcooked! 2`** (`AppID 728880`, `crossplay_branch` `x86_64` `buildid 20253652`, direct 1-hop `DXMT` `D3D11` -> Apple M5, `0` Windows Steam processes) `[VERIFIED]` (`58.8 FPS`, `5.25 ms` GPU, `2054.8 MB` peak unified RAM, `cleanShutdownVerified: true` via Metal HUD + `notover run --record-benchmark`); **`Bloons TD 6`**, **`Oxygen Not Included`**, and **`House Flipper`** pending. | `TASK-303` |
| `TASK-305` | Stage 5 | `ui` | `[DONE]` | Expose `DXMT` / `MetalFX` Spatial Scale slider and Shader Vault purge controls in `NotOverApp`. | `TASK-304` |

---

## Cycle 4 (`v0.4.0`) — Modern AAA DirectX 12 on Metal 4 (`Rung 4`)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-401` | Stage 3 | `recipe` | `[PARTIAL]` | Compile `vkd3d-proton` (`d3d12.dll`, `d3d12core.dll`) into Engine Bundle paired with Mesa `KosmicKrisp` (`d3d12_smoke.exe` built; blocked on `KosmicKrisp` missing `VK_EXT_transform_feedback` & `VK_EXT_dynamic_rendering_unused_attachments` — fork & upstream MR plan tracked in GitHub Issue `#9`). | `TASK-305` |
| `TASK-402` | Stage 3 | `core` | `[DONE]` | Implement `EngineCatalogDownloader` (async HTTPS/file fetch of checksummed FOSS Engine `.tar.zst`/`.tar.gz` bundles + SHA-256 verification + 1-click per-bottle engine upgrade/rollback). | `TASK-401` |
| `TASK-403` | Stage 4 | `runtime` | `[PENDING]` | **[GATE: Rung 4]** Validate **`HITMAN 3` (World of Assassination)** via `vkd3d-proton -> KosmicKrisp -> Metal 4`; benchmark 1% low FPS, unified memory RSS, and repeat-launch `ShaderVault` stutter elimination. | `TASK-401`, `TASK-402` |
| `TASK-404` | Stage 5 | `ui` | `[DONE]` | Build `EngineCatalogView` (download, verify, A/B switch engines per bottle) in `NotOverApp`. | `TASK-403` |

---

## Cycle 5 (`v1.0.0`) — Native Steam Play Shim & Public FOSS Release (`Rung 5`)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-501` | Stage 2 | `bridges` | `[DONE]` | Implement `SteamVDFParser` (`appmanifest_*.acf`, `libraryfolders.vdf`, `compatibilitytool.vdf`) with deterministic unit tests against real Steam library fixtures. | `TASK-404` |
| `TASK-502` | Stage 3 | `bridges` | `[DONE]` | Build open-source **`NotOverSteamShim`** (`notover_steam_shim.c` -> `steam_api64.dll`/`steam_api.dll` + `SteamShimBridge` `AF_UNIX` IPC server, `0 MB` Windows `steamwebhelper.exe` overhead). | `TASK-501` |
| `TASK-503` | Stage 3 | `bridges` | `[DONE]` | Implement `CompatibilityToolInstaller` (`SteamIntegrationService.registerCompatibilityTool`) registering `NotOver` inside `~/Library/Application Support/Steam/compatibilitytools.d/NotOver/`. | `TASK-502` |
| `TASK-504` | Stage 3 | `core` | `[DONE]` | Implement `.app` Spotlight/Dock trampoline bundle generator (`AppTrampolineExporter` + `notover export-app`, `/Applications/Games` / `~/Applications/Games/<Title>.app`). | `TASK-503` |
| `TASK-505` | Stage 4 | `bridges` | `[PENDING]` | **[GATE: Rung 5]** Launch Rung 1–4 games directly from native macOS `Steam.app` Play button; verify Steam Cloud saves, Achievements, Friends lobbies, and `0` orphan processes. | `TASK-503` |
| `TASK-506` | Stage 6 | `repo` | `[DONE]` | Author `THIRD_PARTY_NOTICES.md`, zero-dependency static landing site (`docs/index.html`), and automated `.dmg` CI/release workflow (`.github/workflows/ci-release.yml`). | `TASK-504`, `TASK-505` |

---

## Milestone 1 & Tooling Extensions (`arm64ec-fex`, `notover_test.exe`, HIG UI, Engineering Docs)

| ID | Stage | Scope | Status | Task Description & Acceptance Criteria | Depends On |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TASK-601` | Stage 3 | `engine` | `[DONE]` | Build pure `arm64` Wine `11.23`, `FEX-darwin` (`xtajit64.dll`), and native `arm64` `DXMT v0.81` `winemetal.so` into `wine-11.23-arm64ec-fex-r1`; log stock SIP 32-bit gate in `#4` (`PR #17`). | `TASK-506` |
| `TASK-602` | Stage 4 | `runtime` | `[DONE]` | Add `< 32 KB` `engine-recipes/probes/notover_test.c`, `SelfTestHarnessRunner`, `notover doctor --self-test`, and Advanced UI trigger (`PR #18`, closes `#14`). | `TASK-601` |
| `TASK-603` | Stage 5 | `ui` | `[DONE]` | Revise `NotOverApp` to clean HIG **Standard Mode** default (`single Play/Stop control`), add `Settings` (`Cmd+,`) **Advanced Mode** toggle (`PR #19`, closes `#15`). | `TASK-602` |
| `TASK-604` | Stage 1 | `docs` | `[DONE]` | Migrate project documentation to numbered `agentic-engineering-standard` suite (`documentation/01_SRS.md`..`08_DECISION_LOG.md`), update `CHANGELOG.md` and `README.md` (`PR #20`, closes `#16`). | `TASK-603` |
| `TASK-605` | Stage 3 | `core` | `[DONE]` | Support ordered multi-setup installer sequences (`Base -> DLC -> Patch`) and multi-part `.bin` chunk bundling across `RunInstallerSheet`, `.notover` recipes, and `notover` CLI (`#21`). | `TASK-604` |
| `TASK-607` | Stage 3 | `bridges` | `[DONE]` | Fix `.app` shortcut export to `/Applications/Games`, embed `AppIcon.icns`, add `NSSavePanel` + Finder reveal, and detach LaunchServices spawn. | `TASK-605` |
| `TASK-608` | Stage 3 | `engine` | `[DONE]` | Target `macOS 26.0` (`MacOSX26.5.sdk`, `ac_cv_func_pipe2=no`, `vtool` dylib normalization) across `wine-11.23-arm64ec-fex-r1` recipes and compatibility gate. | `TASK-607` |
| `TASK-609` | Stage 3 | `core` | `[DONE]` | Spawn `wine.app` (`x18` toggle) directly in `EnvironmentSynthesizer` and pre-stage FEX/DXMT DLLs during `switchBottleEngine`. | `TASK-608` |
| `TASK-610` | Stage 3 | `engine` | `[DONE]` | Redirect `highmem` low `KUSER_SHARED_DATA` (`0x7FFE0000`) reads to `0x1007FFE0000` inside `FEX` `Source/Windows/ARM64EC/Module.cpp`, add `kuser_shared_data_smoke.c` probe, and validate `GenshinImpact.exe` on `wine-11.23-arm64ec-fex-r1`. | `TASK-609` |
| `TASK-611` | Stage 3 | `core` | `[DONE]` | Unify `preferredWineLoaderURL` (`wine.app`) and `baseRuntimeEnvironment` across `RegistrySynthesizer`, `DependencyVerbInstaller`, `GameInstallerService`, `SelfTestHarnessRunner`, `NotOverCLI`, and `AppStore`, and serialize `launchGame` behind pending bottle maintenance tasks. | `TASK-610` |
| `TASK-612` | Stage 3 | `engine` | `[DONE]` | Emit `EmitSuspendInterruptCheck()` on backward conditional branches in `FEXCore` `BranchOps.cpp`, add `suspend_spinloop_smoke.c` probe, clear stale FEX DLLs on Rosetta switch, and verify `GenshinImpact.exe` past warning screen through login. | `TASK-611` |
| `TASK-613` | Stage 3 | `engine` | `[DONE]` | Fix Wine `winhttp` async `WinHttpReadData` + `WinHttpCloseHandle` use-after-free crash (`request_handle_closing`, `queue->cancelled`, `read_data_guarded`, `netconn_cancel_io`) across both `wine-11.23-arm64ec-fex-r1` and `wine-11.21-osx64-r1`, deduplicate `osx64` `GStreamer.framework` `libMoltenVK.dylib`, sync `winhttp.dll` on engine switch, and add `winhttp_cancel_smoke.c` Rung 0 probe. | `TASK-612` |
| `TASK-614` | Stage 5 | `ui` | `[DONE]` | Integrate Sparkle 2 (`2.11.1`) via `UpdateController` (`Check for Updates...` + Settings UI), embed & inside-out sign `Sparkle.framework` in `bundle-app.sh`/`sign-notover-app.sh`, wire `xcrun notarytool` + `xcrun stapler` + `appcast.xml` generation into `package-dist.sh`, and fix `GameGridCard` Play overlap + `LiveConsoleContent` `Stderr` picker clipping ahead of `0.5.0`. | `TASK-613` |
| `TASK-615` | Stage 5 | `ui` | `[DONE]` | Fix `GameGridCard` Y-axis `onHover` overflow, stabilize titlebar tabs/toolbar, add `PEIconExtractor` + square game-folder icon discovery, switch `.app` shortcut export to `/Applications/Games` / `~/Applications/Games` with removal, polish Regular/Advanced UI, and ship `documentation/CLI_REFERENCE.md`, `documentation/wiki/`, and `HelpWikiView` for `v0.5.0`. | `TASK-614` |
