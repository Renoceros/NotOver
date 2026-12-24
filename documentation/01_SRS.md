# Software Requirements Specification (SRS) — NotOver

- **Document Status:** `[ACTIVE]`
- **Target Host Platform:** macOS 26.0+ (Apple Silicon `arm64`, 16 KB page kernel, Metal 4; verified on macOS 27.0.1)
- **License:** MIT (`LICENSE`) for Host Orchestrator; OSI-Approved FOSS Licenses for Engine Bundles

---

## Agent & Team Instructions

- Author requirements using `SW-STE100` active voice and `SHALL` / `SHALL NOT` / `SHOULD` / `MAY`.
- Keep every requirement sentence at 25 words or fewer with zero vague terms.
- Tag unresolved architecture or product choices as `[UNDECIDED -> D-XXX]` and log them in [documentation/08_DECISION_LOG.md](./08_DECISION_LOG.md).

---

## 1. Introduction

### 1.1 Purpose
`NotOver` executes unmodified Windows PC games directly inside native macOS `arm64` user-space without Linux virtual machines or proprietary translation runtimes. This document defines functional, interface, non-functional, and scope requirements for `NotOver.app`, `notover` CLI, and FOSS Engine Bundles.

### 1.2 Scope (In vs. Out)

**In Scope:**
- Native Apple Silicon (`arm64`) host orchestration (`NotOverModels`, `NotOverPE`, `NotOverCore`, `NotOverRuntime`, `NotOverBridges`, `NotOverCLI`, `NotOverApp`).
- Primary CPU execution via Wine 11 `ARM64EC` paired with in-process `FEX-darwin` JIT (`xtajit64.dll`), plus an optional `x86_64-rosetta-diagnostic` Engine Bundle profile on macOS 27.
- FOSS graphics routing via 1-hop `DXMT` (D3D10/11 to Metal 4) and `DXVK` / `vkd3d-proton` / `Zink` over Mesa `KosmicKrisp`.
- Instant per-game `WINEPREFIX` cloning via APFS `clonefile(2)`, declarative `.notover` recipe bundles, Content-Addressed `ShaderVault`, and Steam depot / shim integration.

**Explicitly Out of Scope (Permanent Non-Goals):**
- Kernel-level Windows anti-cheat drivers (`vgk.sys`, kernel BattlEye, kernel EAC, Ricochet, GameGuard); compatibility stops at Linux Proton parity.
- Intel (`x86_64`) Mac hosts.
- Linux guest VMs (`libkrun`, `Hypervisor.framework`, `Virtio-GPU Venus`) and closed-source runtimes (`CrossOver`, Apple `D3DMetal` / GPTK).

### 1.3 Definitions & Approved Terms (Glossary)

| Term | Definition |
| :--- | :--- |
| **Bottle** | Isolated per-game `WINEPREFIX` directory cloned from an Engine Golden Template via APFS `clonefile(2)` and governed by `bottle.json`. |
| **Engine Bundle** | Self-contained directory under Application Support containing Wine, `FEX-darwin`, graphics translators, and a SHA-256 checksummed `manifest.json`. |
| **Game Profile** | Persisted JSON record (`game.json`) binding an executable, `PEMetadata`, `GraphicsRoute`, custom title/artwork, and benchmark history. |
| **Golden Template** | Pre-initialized base prefix (`template-prefix/`) stored per Engine Bundle with `Z:\` unmapped and baseline Windows registry keys applied. |
| **Standard Mode** | Default macOS `NotOver.app` interface (`notover.advancedMode = false`) showing only the Games grid, launch controls, and Settings. |
| **Advanced Mode** | Opt-in developer interface (`notover.advancedMode = true`) exposing `Bottles & Engines`, `Console & Tools`, PE telemetry, DXMT/MetalFX sliders, and `test.exe` diagnostics. |
| **Rung (`0`–`5`)** | Progressive validation tier from synthetic C probes (`Rung 0`) through AAA DX12 (`Rung 4`) and native Steam Play (`Rung 5`). |

---

## 2. Overall Description

### 2.1 User Classes & Environments
1. **Standard Mac Player:** Installs `NotOver.app` on Apple Silicon macOS 27+, adds Windows `.exe` installers or `.notover` archives, and launches games in **Standard Mode**.
2. **FOSS Graphics / Wine Contributor:** Uses `notover` CLI and **Advanced Mode** to test `arm64ec-fex` vs `x86_64-rosetta-diagnostic` builds, inspect logs, and run `notover doctor --self-test`.
3. **Target Host Environment:** Apple Silicon (`arm64`, M1–M5), macOS 26.0+ (verified on macOS 27.0.1), APFS volume, SIP enabled, Hardened Runtime active.

### 2.2 Product Constraints
- Host orchestration targets in `Sources/` SHALL compile under Swift 6 (`swiftLanguageModes: [.v6]`) with zero external SwiftPM dependencies.
- LGPL-2.1+ binaries SHALL execute strictly across process boundaries inside standalone Engine Bundles via `posix_spawn`.
- All host source files, markdown documentation, schemas, and commit messages SHALL contain zero emoji codepoints.

### 2.3 Assumptions
- Users legally own any commercial Windows game binaries added to `NotOver`.
- Upstream Apple entitlements restrict low-4GB 32-bit `i386` WoW64 address spaces on stock SIP-enabled macOS 27 unless granted `com.apple.developer.cross-architecture-support` `[UNDECIDED -> D-010]`.

---

## 3. Specific Requirements

### 3.1 Functional Requirements

| ID | Priority | Specification (`SHALL` statement, <= 25 words) | Source |
| :--- | :--- | :--- | :--- |
| `REQ-001` | `P0` | `NotOverPE` SHALL parse PE32, PE32+, and ARM64EC headers, machine types, subsystems, and imported DLLs without executing the binary. | `Sources/NotOverPE/PEBinaryInspector.swift` |
| `REQ-002` | `P0` | `NotOverPE` SHALL detect companion DLLs (`UnityPlayer.dll`, `GameAssembly.dll`) in the game directory to classify DirectX APIs and kernel anti-cheat risks. | `Sources/NotOverPE/PEBinaryInspector.swift` |
| `REQ-003` | `P0` | `EngineRegistryActor` SHALL discover installed Engine Bundles, validate `manifest.json` conformance, and check required Mach-O runtime entitlements before launch. | `Sources/NotOverCore/EngineRegistryActor.swift` |
| `REQ-004` | `P0` | `EngineRegistryActor` SHALL rank `arm64ec-fex` engines ahead of `x86_64-rosetta-diagnostic` engines when selecting the default runtime. | `Sources/NotOverCore/EngineRegistryActor.swift` |
| `REQ-005` | `P0` | `BottleCloneService` SHALL create new bottles by cloning an Engine Golden Template using APFS `clonefile(2)`. | `Sources/NotOverCore/BottleCloneService.swift` |
| `REQ-006` | `P0` | `BottleCloneService` SHALL omit unrestricted `Z:\` host root symlinks by default and map `G:\` exclusively to the game directory. | `Sources/NotOverCore/BottleCloneService.swift` |
| `REQ-007` | `P0` | `BottleCloneService` SHALL canonicalize target paths and reject any delete or mutate operation outside the NotOver Bottles root. | `Sources/NotOverCore/BottleCloneService.swift` |
| `REQ-008` | `P0` | `GraphicsRouter` SHALL select `dxmt_d3d11`, `dxvk_d3d9`, `vkd3d_proton_d3d12`, `zink_opengl`, `winevulkan_passthrough`, or `gdi_software` from `PEMetadata` and user overrides. | `Sources/NotOverCore/GraphicsRouter.swift` |
| `REQ-009` | `P0` | `EnvironmentSynthesizer` SHALL construct an isolated Wine environment without setting `VK_ICD_FILENAMES` on direct `DXMT` D3D11 launches unless overridden. | `Sources/NotOverCore/EnvironmentSynthesizer.swift` |
| `REQ-010` | `P0` | `WineProcessSupervisor` SHALL launch Wine via `posix_spawn` in a dedicated process group (`POSIX_SPAWN_SETPGROUP`) and stream bounded log output. | `Sources/NotOverRuntime/WineProcessSupervisor.swift` |
| `REQ-011` | `P0` | `WineProcessSupervisor` SHALL sample `proc_pid_rusage` unified memory footprint periodically and cleanly reap `wineserver` and descendant child processes on exit. | `Sources/NotOverRuntime/WineProcessSupervisor.swift` |
| `REQ-012` | `P1` | `GameInstallerService` SHALL auto-order multi-setup installers (`Base -> DLC -> Patch`), monitor child processes, and register the resulting game executable. | `Sources/NotOverCore/GameInstallerService.swift` |
| `REQ-013` | `P1` | `NotOverRecipeService` SHALL export and import Zip64 `.notover` archives containing `notover-recipe.json`, icons, `installerSteps`, and `.bin` chunk payloads. | `Sources/NotOverCore/NotOverRecipeService.swift` |
| `REQ-014` | `P1` | `RegistrySynthesizer` and `ShaderVaultManager` SHALL apply DPI, Retina, Windows version, and content-addressed shader cache directories before launch. | `Sources/NotOverCore/RegistrySynthesizer.swift` |
| `REQ-015` | `P1` | `SelfTestHarnessRunner` SHALL execute `notover_test.exe` across Win32 window, DXMT D3D11, `Z:\` quarantine, and Steam env probes via CLI and GUI. | `Sources/NotOverRuntime/SelfTestHarnessRunner.swift` |
| `REQ-016` | `P0` | `NotOverApp` SHALL launch in **Standard Mode** by default with a single Play or Stop control per game card. | `Sources/NotOverApp/NotOverApp.swift` |
| `REQ-017` | `P0` | `NotOverApp` SHALL expose `Settings` (`Cmd+,`) with an `Advanced Mode` toggle unlocking Bottle, Engine, DXMT, Console, and Diagnostic views. | `Sources/NotOverApp/NotOverApp.swift` |
| `REQ-018` | `P2` | `NotOverBridges` SHALL parse Steam VDF manifests, invoke `DepotDownloader` for Windows depots, and export Dock `.app` trampolines. | `Sources/NotOverBridges/` |

### 3.2 External Interface Requirements
- **CLI Interface (`notover`):** Subcommands `doctor` (including `--self-test`), `inspect`, `engine`, `bottle`, `game`, `run`, `verb`, `vault`, `export-app`, `export-recipe`, `import-recipe`, `steam`, and `self-check`.
- **GUI Interface (`NotOver.app`):** Native macOS SwiftUI `NavigationSplitView` application matching `Settings` (`Cmd+,`), **Standard Mode**, and **Advanced Mode** layouts.
- **Filesystem Contracts:** JSON files validating against `contracts/engine-manifest.schema.json`, `contracts/bottle-config.schema.json`, `contracts/game-profile.schema.json`, and `contracts/notover-recipe.schema.json`.
- **Runtime Bridge (`NotOverSteamShim`):** `AF_UNIX` socket protocol defined in `Sources/NotOverBridges/SteamShimBridge.swift` `[UNDECIDED -> D-012]`.

### 3.3 Non-Functional Requirements (Measurable Budgets)

| ID | Attribute | Target Metric | Verification Method |
| :--- | :--- | :--- | :--- |
| `NFR-001` | PE Inspection Latency | `PEBinaryInspector.inspect` completes in `<= 10 ms` per local executable. | `swift test` benchmark check |
| `NFR-002` | APFS Bottle Provisioning | `BottleCloneService.createBottle` completes in `<= 50 ms` on APFS with `~0 MB` initial extent copy. | `NotOverCoreTests` + timed CLI check |
| `NFR-003` | Deterministic Orphan Reap | `WineProcessSupervisor.stop` leaves `0` prefix Wine processes within `5.0 s` of stop signal. | `RuntimeSupervisorTests` + `ps` audit |
| `NFR-004` | Self-Test Probe Size | Compiled `engine-recipes/probes/notover_test.exe` binary size stays `< 32768` bytes (`14848` bytes verified). | `build-probes.sh` + `wc -c` check |
| `NFR-005` | Host App Budget | Compiled `NotOver.app` Mach-O executables stay lightweight with zero Electron or web runtimes; zero background daemons (`0 MB` idle RSS). | `bundle-app.sh` size output |
| `NFR-006` | Local-First Privacy | `NotOver` emits `0` analytics calls and opens network connections only on explicit user actions. | Code audit of `URLSession` call sites |

---

## 4. Open Questions & Readiness Gate

1. **32-bit `i386` WoW64 Entitlement Gate `[UNDECIDED -> D-010]` (GitHub `#4`):** Stock macOS 27 SIP+AMFI rejects sub-4GB `MAP_FIXED` reservations without `com.apple.developer.cross-architecture-support`; `wine-11.23-arm64ec-fex-r1` defaults to 16 KB `highmem` 64-bit execution.
2. **DirectX 12 `KosmicKrisp` Extensions `[UNDECIDED -> D-011]` (GitHub `#9`):** Implementing `VK_EXT_transform_feedback` and `VK_EXT_dynamic_rendering_unused_attachments` in a Mesa `KosmicKrisp` fork is pending Milestone 3.
3. **Full `lsteamclient` IPC Bridge `[UNDECIDED -> D-012]` (GitHub `#7`):** Expanding `NotOverSteamShim` from ping stub to Steam Cloud/Friends/Achievements IPC is scheduled for Milestone 2.
